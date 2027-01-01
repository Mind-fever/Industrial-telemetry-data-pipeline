// Generador de carga de los ensayos de v2. No es parte del middleware.
//
// Envía lecturas al núcleo por HTTP, por el mismo punto que los adaptadores. Lo
// que envía se puede calcular de antemano: la serie i mide una vez por segundo,
// en el instante inicio + k segundos + i/SERIES, y su valor es valor(i, k). Así,
// al final, se compara la base con lo esperado evento por evento.
//
// Como un adaptador, no da por entregada una lectura hasta el 204 y mientras
// tanto la reintenta con la misma hora.
//
// Escribe una línea JSON al empezar y, al terminar, una por segundo
// ("segundo"), una por reintento ("reintento", hasta maxDetalle) y el resumen.
// El registro por segundo dice si un atraso fue del sistema o del generador
// (registro.go).
//
// Configuración por variable de entorno:
//
//	NUCLEO_URL  núcleo (por defecto http://nucleo:8080)
//	SERIES      cantidad de series, que es también la cantidad de eventos por segundo
//	SEGUNDOS    duración
//	EN_PARALELO peticiones a la vez, como máximo (por defecto 64, como en docs/v2/003)
//	REPARTO     "dns" (por defecto): decide Docker en cada conexión nueva;
//	            "turnos": una petición a cada dirección del núcleo, en orden
package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"net/url"
	"os"
	"os/signal"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"

	"github.com/Mind-fever/Industrial-telemetry-data-pipeline/internal/lectura"
)

const (
	reintento = 500 * time.Millisecond
	// atrasoFinal corta el envío: con 1 s de atraso el escalón ya no vale o
	// falló, y seguir solo alarga la corrida.
	atrasoFinal = 30 * time.Second
	maxDetalle  = 1000 // reintentos con su línea; el resto solo se cuenta
)

func main() {
	base := os.Getenv("NUCLEO_URL")
	if base == "" {
		base = "http://nucleo:8080"
	}
	destinos, err := direcciones(base, os.Getenv("REPARTO"))
	if err != nil {
		log.Fatal(err)
	}
	series, segundos := entero("SERIES"), entero("SEGUNDOS")
	enParalelo := 64
	if os.Getenv("EN_PARALELO") != "" {
		enParalelo = entero("EN_PARALELO")
	}
	cliente := &http.Client{Timeout: 2 * time.Second, Transport: &http.Transport{MaxIdleConnsPerHost: enParalelo}}

	var wg sync.WaitGroup
	turno := make(chan struct{}, enParalelo)
	inicio := time.Now().Truncate(time.Second).Add(2 * time.Second)
	reg := nuevoRegistro(inicio, enParalelo)
	escribir(map[string]any{"inicio_ns": strconv.FormatInt(inicio.UnixNano(), 10), "series": series, "segundos": segundos, "en_paralelo": enParalelo, "destinos": destinos})

	// Si el sistema se traba, los envíos quedan esperando y esto no termina nunca.
	// Al detenerlo escribe igual lo de cada segundo: es cuando más hace falta.
	corte := make(chan os.Signal, 1)
	signal.Notify(corte, syscall.SIGTERM)
	go func() {
		<-corte
		reg.cortar(escribir)
		os.Exit(1)
	}()

	enviados := 0
	for ; enviados < series*segundos; enviados++ {
		i, k := enviados%series, enviados/series
		hora := inicio.Add(time.Duration(k)*time.Second + time.Duration(i)*time.Second/time.Duration(series))
		time.Sleep(time.Until(hora))
		if time.Since(hora) > atrasoFinal {
			break
		}
		// Los lugares se miran antes de tomar uno: si están todos ocupados,
		// este envío va a esperar al sistema.
		ocupados := len(turno)
		turno <- struct{}{}
		ahora := time.Now()
		reg.envio(ahora, ahora.Sub(hora), ocupados)
		destino := destinos[enviados%len(destinos)] + lectura.Ruta
		wg.Add(1)
		go func() {
			defer func() { <-turno; wg.Done() }()
			cuerpo, _ := json.Marshal(lectura.Lectura{Fuente: "carga-01", Origen: "s-" + strconv.Itoa(i), Valor: valor(i, k), Timestamp: hora.UnixNano()})
			for {
				t := time.Now()
				codigo, motivo := enviar(cliente, destino, cuerpo)
				reg.respuesta(t, time.Since(t))
				switch codigo {
				case http.StatusNoContent:
					return
				case http.StatusUnprocessableEntity:
					reg.rechazo()
					return
				}
				reg.reintento(time.Now(), motivo)
				time.Sleep(reintento)
			}
		}()
	}
	finEnvio := time.Since(inicio)
	wg.Wait()
	reg.volcar(escribir, enviados, series*segundos, finEnvio)
}

// valor es distinto para cada serie y cada vuelta, y exacto en punto flotante.
func valor(i, k int) float64 { return float64(i) + float64(k%1000)/1024 }

// enviar devuelve el código de la respuesta o, si no hubo, 0 y el motivo.
func enviar(c *http.Client, url string, cuerpo []byte) (int, string) {
	resp, err := c.Post(url, "application/json", bytes.NewReader(cuerpo))
	if err != nil {
		var red net.Error
		if errors.As(err, &red) && red.Timeout() {
			return 0, "sin respuesta en 2 s"
		}
		return 0, "conexión: " + errors.Unwrap(err).Error()
	}
	texto, _ := io.ReadAll(io.LimitReader(resp.Body, 200))
	io.Copy(io.Discard, resp.Body)
	resp.Body.Close()
	return resp.StatusCode, fmt.Sprintf("%d %s", resp.StatusCode, strings.TrimSpace(string(texto)))
}

// direcciones devuelve a dónde mandar. Con "turnos" busca todas las
// direcciones del nombre, una por copia del núcleo.
func direcciones(base, reparto string) ([]string, error) {
	switch reparto {
	case "", "dns":
		return []string{base}, nil
	case "turnos":
		u, err := url.Parse(base)
		if err != nil {
			return nil, fmt.Errorf("NUCLEO_URL: %w", err)
		}
		ips, err := net.LookupHost(u.Hostname())
		if err != nil {
			return nil, fmt.Errorf("NUCLEO_URL: %w", err)
		}
		destinos := make([]string, len(ips))
		for i, ip := range ips {
			destinos[i] = u.Scheme + "://" + net.JoinHostPort(ip, u.Port())
		}
		return destinos, nil
	}
	return nil, fmt.Errorf("REPARTO %q: tiene que ser dns o turnos", reparto)
}

func escribir(v any) {
	b, err := json.Marshal(v)
	if err != nil {
		log.Fatal(err)
	}
	fmt.Println(string(b))
}

func entero(nombre string) int {
	n, err := strconv.Atoi(os.Getenv(nombre))
	if err != nil || n <= 0 {
		log.Fatalf("%s tiene que ser un entero positivo", nombre)
	}
	return n
}
