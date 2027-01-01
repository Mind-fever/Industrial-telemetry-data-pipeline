package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math"
	"sort"
	"strconv"
	"strings"
	"time"

	"github.com/nats-io/nats.go/jetstream"

	"github.com/Mind-fever/Industrial-telemetry-data-pipeline/internal/evento"
	"github.com/Mind-fever/Industrial-telemetry-data-pipeline/internal/metricas"
)

// Stream de métricas (A4, 4.8). Lo crea o lo actualiza la persistencia al
// arrancar, porque es su consumidora; los demás componentes solo publican.
// Mismo criterio que el de telemetría: cola de trabajo en disco, que rechaza
// lo nuevo al llenarse. Las muestras no llevan Nats-Msg-Id: no se reintentan,
// y una reentrega hacia InfluxDB cae sobre el mismo punto.
const streamMetricas = "METRICAS"

// crearStreamMetricas devuelve la configuración efectiva que quedó en el
// servidor.
func crearStreamMetricas(ctx context.Context, js jetstream.JetStream, maxBytes int64) (jetstream.StreamConfig, error) {
	s, err := js.CreateOrUpdateStream(ctx, jetstream.StreamConfig{
		Name:      streamMetricas,
		Subjects:  []string{metricas.PrefijoSubject + ">"},
		Retention: jetstream.WorkQueuePolicy,
		Storage:   jetstream.FileStorage,
		Discard:   jetstream.DiscardNew,
		MaxBytes:  maxBytes,
	})
	if err != nil {
		return jetstream.StreamConfig{}, err
	}
	return s.CachedInfo().Config, nil
}

// muestraRecibida es la muestra tal como llega, con el timestamp como puntero
// para distinguir ausente o null de un cero explícito, como el evento de
// telemetría (evento.go).
type muestraRecibida struct {
	Medicion  string             `json:"medicion"`
	Etiquetas map[string]string  `json:"etiquetas"`
	Enteros   map[string]int64   `json:"enteros"`
	Reales    map[string]float64 `json:"reales"`
	Timestamp *int64             `json:"timestamp"`
}

// pendienteDeMuestra es la conversión del procesador de métricas: lee la
// muestra, comprueba su formato y arma su punto con el timestamp de la
// muestra, no con la hora de escritura. Así, las muestras acumuladas durante
// un corte de la base ocupan su instante original.
func pendienteDeMuestra(datos []byte) (pendiente, error) {
	var r muestraRecibida
	dec := json.NewDecoder(bytes.NewReader(datos))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&r); err != nil {
		return pendiente{}, fmt.Errorf("muestra ilegible: %v", err)
	}
	if err := dec.Decode(&struct{}{}); !errors.Is(err, io.EOF) {
		return pendiente{}, errors.New("muestra ilegible: hay datos después del objeto")
	}
	if r.Timestamp == nil {
		return pendiente{}, errors.New("la muestra no tiene timestamp")
	}
	m := metricas.Muestra{Medicion: r.Medicion, Etiquetas: r.Etiquetas, Enteros: r.Enteros, Reales: r.Reales, Timestamp: *r.Timestamp}
	if err := validarMuestra(m); err != nil {
		return pendiente{}, err
	}
	return pendiente{linea: lineaDeMuestra(m), id: idDeMuestra(m), muestra: &m}, nil
}

// validarMuestra exige nombres del alfabeto de A5, 5.3 (así no hay nada que
// escapar), una medición distinta de la de telemetría (A5, 5.5 y A6, 6.5: las
// métricas van en mediciones aparte), al menos un campo, cada clave con un solo tipo, reales finitos y
// un timestamp dentro del rango de InfluxDB.
func validarMuestra(m metricas.Muestra) error {
	if !evento.NombreValido(m.Medicion) {
		return fmt.Errorf("medición %q no respeta el alfabeto de los nombres", m.Medicion)
	}
	if m.Medicion == medicion {
		return fmt.Errorf("la medición %q es de la telemetría: las métricas van en mediciones aparte", medicion)
	}
	for k, v := range m.Etiquetas {
		if !evento.NombreValido(k) || !evento.NombreValido(v) {
			return fmt.Errorf("etiqueta %q=%q no respeta el alfabeto de los nombres", k, v)
		}
	}
	if len(m.Enteros)+len(m.Reales) == 0 {
		return errors.New("la muestra no tiene campos")
	}
	for k := range m.Enteros {
		if !evento.NombreValido(k) {
			return fmt.Errorf("campo %q no respeta el alfabeto de los nombres", k)
		}
		if _, repetido := m.Reales[k]; repetido {
			return fmt.Errorf("el campo %q aparece como entero y como real: cada campo tiene un solo tipo", k)
		}
	}
	for k, v := range m.Reales {
		if !evento.NombreValido(k) {
			return fmt.Errorf("campo %q no respeta el alfabeto de los nombres", k)
		}
		if math.IsNaN(v) || math.IsInf(v, 0) {
			return fmt.Errorf("campo %q no finito", k)
		}
	}
	if m.Timestamp < tsMinimo || m.Timestamp > tsMaximo {
		return fmt.Errorf("timestamp %d fuera del rango de InfluxDB", m.Timestamp)
	}
	return nil
}

// lineaDeMuestra arma el punto: etiquetas y campos en orden alfabético, los
// enteros con sufijo i y los reales sin sufijo, así cada campo conserva su
// tipo aunque un real valga 3.
func lineaDeMuestra(m metricas.Muestra) string {
	var b strings.Builder
	b.WriteString(m.Medicion)
	for _, k := range ordenadas(m.Etiquetas) {
		b.WriteString("," + k + "=" + m.Etiquetas[k])
	}
	campos := make([]string, 0, len(m.Enteros)+len(m.Reales))
	for k, v := range m.Enteros {
		campos = append(campos, k+"="+strconv.FormatInt(v, 10)+"i")
	}
	for k, v := range m.Reales {
		campos = append(campos, k+"="+strconv.FormatFloat(v, 'g', -1, 64))
	}
	sort.Strings(campos)
	b.WriteString(" " + strings.Join(campos, ","))
	b.WriteString(" " + strconv.FormatInt(m.Timestamp, 10))
	return b.String()
}

// idDeMuestra identifica una muestra en el log: medición, etiquetas y
// timestamp, que es también lo que identifica su punto en InfluxDB.
func idDeMuestra(m metricas.Muestra) string {
	id := m.Medicion
	for _, k := range ordenadas(m.Etiquetas) {
		id += ":" + m.Etiquetas[k]
	}
	return id + ":" + strconv.FormatInt(m.Timestamp, 10)
}

func ordenadas(m map[string]string) []string {
	claves := make([]string, 0, len(m))
	for k := range m {
		claves = append(claves, k)
	}
	sort.Strings(claves)
	return claves
}

// muestrasDeLatencia convierte el resumen del período en una muestra por
// fuente con observaciones, con el timestamp de la toma. Si todas las
// observaciones de una fuente quedaron excluidas, la muestra lleva solo
// eventos (0) y excluidas: una media o un p95 en 0 se leerían como una
// latencia excelente.
func muestrasDeLatencia(resumen map[string]resumenLatencia, ts int64) []metricas.Muestra {
	var ms []metricas.Muestra
	for _, f := range fuentesOrdenadas(resumen) {
		r := resumen[f]
		campos := map[string]int64{
			"eventos":   int64(r.Eventos),
			"excluidas": int64(r.Excluidas),
		}
		if r.Eventos > 0 {
			campos["media_ns"] = int64(r.Media)
			campos["p50_ns"] = int64(r.P50)
			campos["p95_ns"] = int64(r.P95)
			campos["max_ns"] = int64(r.Maximo)
		}
		ms = append(ms, metricas.Muestra{
			Medicion:  "latencia",
			Etiquetas: map[string]string{"fuente": f},
			Enteros:   campos,
			Timestamp: ts,
		})
	}
	return ms
}

func fuentesOrdenadas(resumen map[string]resumenLatencia) []string {
	fuentes := make([]string, 0, len(resumen))
	for f := range resumen {
		fuentes = append(fuentes, f)
	}
	sort.Strings(fuentes)
	return fuentes
}

// lineaDeLatencia es la línea de log de una fuente, con el mismo resumen y el
// mismo timestamp que la muestra.
func lineaDeLatencia(fuente string, r resumenLatencia, ts int64) string {
	if r.Eventos == 0 {
		return fmt.Sprintf("latencia %s: ts=%d eventos=0 excluidas=%d", fuente, ts, r.Excluidas)
	}
	return fmt.Sprintf("latencia %s: ts=%d eventos=%d excluidas=%d media=%s p50=%s p95=%s max=%s",
		fuente, ts, r.Eventos, r.Excluidas, r.Media.Round(time.Millisecond), r.P50.Round(time.Millisecond),
		r.P95.Round(time.Millisecond), r.Maximo.Round(time.Millisecond))
}
