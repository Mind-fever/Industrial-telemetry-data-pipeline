package main

import (
	"bytes"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"

	"github.com/Mind-fever/Industrial-telemetry-data-pipeline/internal/evento"
)

// medicion es la medición única de la telemetría (A5, 5.5).
const medicion = "telemetria"

// linea arma el punto de un evento en el formato de escritura de InfluxDB 1.x
// (line protocol): las cuatro etiquetas en orden alfabético, el valor como
// único campo y el timestamp en nanosegundos, sin convertir. El valor va sin
// sufijo, así InfluxDB lo guarda siempre como número de punto flotante, aunque
// sea entero (125 y no 125i). No hace falta escapar nada: decodificar ya
// comprobó que los nombres y la unidad no tienen espacios, comas ni signos
// igual.
func linea(e evento.Evento) string {
	return medicion +
		",activo=" + e.Activo +
		",fuente=" + e.Fuente +
		",unidad=" + e.Unidad +
		",variable=" + e.Variable +
		" valor=" + strconv.FormatFloat(e.Valor, 'g', -1, 64) +
		" " + strconv.FormatInt(e.Timestamp, 10)
}

// errRechazo es la respuesta 400 de InfluxDB. Puede ser de dos clases:
//
//   - Escritura parcial: InfluxDB 1.13.2 la responde con el texto de
//     tsdb.PartialWriteError, que empieza con "partial write:" (tsdb/shard.go;
//     services/httpd/handler.go). Algunos puntos entraron y otros no, por
//     ejemplo uno fuera de la política de retención, y la respuesta no dice
//     cuáles. Vale la pena aislar evento por evento.
//   - Cualquier otro 400 (genérico): la causa es desconocida o común a toda la
//     petición. Aislar repetiría la misma falla, así que no se intenta.
//
// En los dos casos el 400 no habilita ningún ack.
type errRechazo struct {
	cuerpo  string
	parcial bool
}

func (e *errRechazo) Error() string {
	if e.parcial {
		return "InfluxDB rechazó parte de la escritura (400): " + e.cuerpo
	}
	return "InfluxDB rechazó la escritura (400, causa no reconocida como escritura parcial): " + e.cuerpo
}

// marcaParcial es el comienzo del texto de una escritura parcial en InfluxDB
// 1.13.2 (tsdb.PartialWriteError).
const marcaParcial = "partial write:"

// clase de un error de escritura, para que el procesador elija qué hacer.
type clase int

const (
	falloComun      clase = iota // red, timeout, redirección o 5xx
	rechazoParcial               // 400 de escritura parcial: se aísla
	rechazoGenerico              // otro 400: se devuelve todo con una sola petición
)

// clasificar distingue un 400 de escritura parcial, otro 400 y un fallo común.
func clasificar(err error) clase {
	var r interface{ clase() clase }
	if errors.As(err, &r) {
		return r.clase()
	}
	return falloComun
}

func (e *errRechazo) clase() clase {
	if e.parcial {
		return rechazoParcial
	}
	return rechazoGenerico
}

// escritorInflux escribe puntos en InfluxDB por HTTP, con la biblioteca estándar.
type escritorInflux struct {
	url     string
	cliente *http.Client
}

// nuevoEscritor apunta al endpoint /write de la base. El timeout tiene que ser
// menor que la espera de confirmación del consumidor, como medida práctica:
// el timeout no cancela una escritura que InfluxDB ya recibió (Notas para la
// Fase III); la protección ante escrituras superpuestas es la idempotencia.
func nuevoEscritor(base, baseDatos string, timeout time.Duration) *escritorInflux {
	return &escritorInflux{
		url: strings.TrimRight(base, "/") + "/write?db=" + url.QueryEscape(baseDatos) + "&precision=ns",
		cliente: &http.Client{
			Timeout: timeout,
			// No se siguen redirecciones, como en internal/envio: una
			// redirección hacia algo que responda 204 confirmaría puntos que
			// /write nunca escribió. Una redirección es un fallo común.
			CheckRedirect: func(*http.Request, []*http.Request) error {
				return http.ErrUseLastResponse
			},
		},
	}
}

// escribir manda los puntos en una sola petición. Devuelve nil solo con 204,
// que es la única respuesta que confirma la escritura de todos los puntos.
func (w *escritorInflux) escribir(ps []pendiente) error {
	cuerpo := strings.Join(lineasDe(ps), "\n")
	resp, err := w.cliente.Post(w.url, "text/plain; charset=utf-8", bytes.NewBufferString(cuerpo))
	if err != nil {
		return fmt.Errorf("escritura en InfluxDB: %w", err)
	}
	defer resp.Body.Close()
	detalle, _ := io.ReadAll(io.LimitReader(resp.Body, 1024))
	switch resp.StatusCode {
	case http.StatusNoContent:
		return nil
	case http.StatusBadRequest:
		texto := strings.TrimSpace(string(detalle))
		return &errRechazo{cuerpo: texto, parcial: strings.Contains(texto, marcaParcial)}
	default:
		return fmt.Errorf("InfluxDB respondió %d: %s", resp.StatusCode, strings.TrimSpace(string(detalle)))
	}
}

func (w *escritorInflux) confirmacion() string { return "InfluxDB respondió 204" }
