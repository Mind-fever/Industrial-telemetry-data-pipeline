package main

import (
	"encoding/json"
	"log"
	"math"
	"net/http"
	"sync"
	"time"
)

// maxCasillas acota el histograma: una casilla por milisegundo, hasta 2 s. Lo
// que tarda más (un corte de la base) se cuenta junto, en mayores.
const maxCasillas = 2000

// histograma cuenta duraciones desde el arranque del proceso, con memoria
// fija. A diferencia de los percentiles de cada período (latencia.go), dos
// lecturas se pueden restar, y de la diferencia sale el percentil de todo el
// intervalo, con 1 ms de resolución (docs/v2/003-capacidad-y-latencia).
type histograma struct {
	casillas  [maxCasillas]uint64 // la casilla i cuenta de i ms a menos de i+1 ms
	mayores   uint64              // 2 s o más
	negativas uint64              // relojes o timestamps adelantados: aparte, no como cero
	sumaMs    float64             // para la media, sin las negativas
}

func (h *histograma) sumar(d time.Duration) {
	if d < 0 {
		h.negativas++
		return
	}
	h.sumaMs += float64(d) / float64(time.Millisecond)
	if i := d / time.Millisecond; i < maxCasillas {
		h.casillas[i]++
		return
	}
	h.mayores++
}

// marcas son los instantes de un evento confirmado, en nanosegundos Unix.
type marcas struct {
	lectura   int64 // timestamp del evento
	cola      int64 // guardado en JetStream; 0 si el mensaje no lo trae
	cierre    int64 // el lote se cerró y empieza a procesarse
	respuesta int64 // 204 de InfluxDB
}

// tramosDeFuente reparte la latencia de ingesta de una fuente en sus tramos.
// total es la misma latencia que resume latencia.go.
type tramosDeFuente struct {
	total        histograma
	lecturaACola histograma
	colaACierre  histograma // contiene la espera para juntar el lote
	cierreA204   histograma // conversión del lote y escritura
	sinMarcaCola uint64     // eventos sin hora de guardado: faltan en los dos tramos de la cola
	fueraDeRango uint64     // la distancia no entra en un time.Duration: no suman en ningún tramo
}

// tramos guarda los histogramas de cada fuente. Los llena el procesador de
// telemetría y los lee GET /latencias.
type tramos struct {
	mu        sync.Mutex
	porFuente map[string]*tramosDeFuente
}

func nuevosTramos() *tramos {
	return &tramos{porFuente: map[string]*tramosDeFuente{}}
}

func (t *tramos) registrar(fuente string, m marcas) {
	t.mu.Lock()
	defer t.mu.Unlock()
	f := t.porFuente[fuente]
	if f == nil {
		f = &tramosDeFuente{}
		t.porFuente[fuente] = f
	}
	// El mismo límite que en latencias.registrar.
	if m.lectura < 0 && m.respuesta > math.MaxInt64+m.lectura {
		f.fueraDeRango++
		return
	}
	f.total.sumar(time.Duration(m.respuesta - m.lectura))
	f.cierreA204.sumar(time.Duration(m.respuesta - m.cierre))
	if m.cola == 0 {
		f.sinMarcaCola++
		return
	}
	f.lecturaACola.sumar(time.Duration(m.cola - m.lectura))
	f.colaACierre.sumar(time.Duration(m.cierre - m.cola))
}

// histogramaJSON omite las casillas vacías del final, que son casi todas.
type histogramaJSON struct {
	Casillas  []uint64 `json:"casillas_1ms"`
	Mayores   uint64   `json:"mayores"`
	Negativas uint64   `json:"negativas"`
	SumaMs    float64  `json:"suma_ms"`
}

func (h *histograma) json() histogramaJSON {
	n := maxCasillas
	for n > 0 && h.casillas[n-1] == 0 {
		n--
	}
	// Copia: la respuesta se escribe después de soltar el mutex.
	casillas := append([]uint64{}, h.casillas[:n]...)
	return histogramaJSON{Casillas: casillas, Mayores: h.mayores, Negativas: h.negativas, SumaMs: h.sumaMs}
}

type fuenteJSON struct {
	Total        histogramaJSON `json:"total"`
	LecturaACola histogramaJSON `json:"lectura_a_cola"`
	ColaACierre  histogramaJSON `json:"cola_a_cierre"`
	CierreA204   histogramaJSON `json:"cierre_a_204"`
	SinMarcaCola uint64         `json:"sin_marca_cola"`
	FueraDeRango uint64         `json:"fuera_de_rango"`
}

// ServeHTTP responde los histogramas acumulados, por fuente.
func (t *tramos) ServeHTTP(w http.ResponseWriter, _ *http.Request) {
	t.mu.Lock()
	respuesta := make(map[string]fuenteJSON, len(t.porFuente))
	for fuente, f := range t.porFuente {
		respuesta[fuente] = fuenteJSON{
			Total:        f.total.json(),
			LecturaACola: f.lecturaACola.json(),
			ColaACierre:  f.colaACierre.json(),
			CierreA204:   f.cierreA204.json(),
			SinMarcaCola: f.sinMarcaCola,
			FueraDeRango: f.fueraDeRango,
		}
	}
	t.mu.Unlock()
	w.Header().Set("Content-Type", "application/json")
	if err := json.NewEncoder(w).Encode(respuesta); err != nil {
		log.Printf("latencias: respuesta incompleta: %v", err)
	}
}
