package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"sync/atomic"
	"testing"
	"time"
)

// leerLatencias pide GET /latencias como lo hace el script de los ensayos.
func leerLatencias(t *testing.T, tr *tramos) map[string]fuenteJSON {
	t.Helper()
	w := httptest.NewRecorder()
	tr.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/latencias", nil))
	var r map[string]fuenteJSON
	if err := json.Unmarshal(w.Body.Bytes(), &r); err != nil {
		t.Fatalf("respuesta ilegible: %v", err)
	}
	return r
}

// unica comprueba que hay una sola observación y que está en la casilla ms.
func unica(t *testing.T, nombre string, h histogramaJSON, ms int) {
	t.Helper()
	if len(h.Casillas) != ms+1 || h.Casillas[ms] != 1 || h.Mayores != 0 || h.Negativas != 0 {
		t.Fatalf("%s: %+v, se esperaba una observación de %d ms", nombre, h, ms)
	}
	for _, n := range h.Casillas[:ms] {
		if n != 0 {
			t.Fatalf("%s: hay observaciones de más: %+v", nombre, h)
		}
	}
}

func TestCasillasDelHistograma(t *testing.T) {
	var h histograma
	for _, d := range []time.Duration{
		0, 999 * time.Microsecond, // casilla 0
		time.Millisecond,           // casilla 1
		2*time.Second - 1,          // última casilla
		2 * time.Second, time.Hour, // mayores
		-1, // negativa: no es un cero
	} {
		h.sumar(d)
	}
	if h.casillas[0] != 2 || h.casillas[1] != 1 || h.casillas[maxCasillas-1] != 1 || h.mayores != 2 || h.negativas != 1 {
		t.Fatalf("0:%d 1:%d última:%d mayores:%d negativas:%d",
			h.casillas[0], h.casillas[1], h.casillas[maxCasillas-1], h.mayores, h.negativas)
	}
}

// Un evento leído en 0, guardado a los 5 ms, con el lote cerrado a los 55 y
// respondido a los 65: cada tramo recibe su parte y suman el total.
func TestTramosDeUnEvento(t *testing.T) {
	const ms = int64(time.Millisecond)
	base := int64(1794830400000000000)
	tr := nuevosTramos()
	tr.registrar("modbus-01", marcas{lectura: base, cola: base + 5*ms, cierre: base + 55*ms, respuesta: base + 65*ms})

	f := leerLatencias(t, tr)["modbus-01"]
	unica(t, "lectura a cola", f.LecturaACola, 5)
	unica(t, "cola a cierre", f.ColaACierre, 50)
	unica(t, "cierre a 204", f.CierreA204, 10)
	unica(t, "total", f.Total, 65)
	if suma := f.LecturaACola.SumaMs + f.ColaACierre.SumaMs + f.CierreA204.SumaMs; suma != f.Total.SumaMs {
		t.Fatalf("los tramos suman %v ms y el total es %v ms", suma, f.Total.SumaMs)
	}
}

// Leer no vacía los histogramas: los ensayos leen a los 20 s y al final, y
// restan. Cada fuente lleva los suyos.
func TestDosLecturasSeRestan(t *testing.T) {
	const ms = int64(time.Millisecond)
	tr := nuevosTramos()
	evento := func(fuente string, total int64) {
		tr.registrar(fuente, marcas{lectura: ms, cola: 2 * ms, cierre: 2 * ms, respuesta: ms + total*ms})
	}
	evento("modbus-01", 30)
	antes := leerLatencias(t, tr)
	evento("modbus-01", 30)
	evento("modbus-01", 40)
	evento("mqtt-01", 7)
	despues := leerLatencias(t, tr)

	a, d := antes["modbus-01"].Total, despues["modbus-01"].Total
	if d.Casillas[30]-a.Casillas[30] != 1 || d.Casillas[40] != 1 || d.SumaMs-a.SumaMs != 70 {
		t.Fatalf("antes %+v, después %+v", a, d)
	}
	unica(t, "mqtt-01", despues["mqtt-01"].Total, 7)
}

// Sin la hora de guardado no se inventan los tramos de la cola, y un timestamp
// que no entra en un time.Duration no suma en ninguno.
func TestTramosSinObservacion(t *testing.T) {
	const ms = int64(time.Millisecond)
	base := int64(1794830400000000000)
	tr := nuevosTramos()
	tr.registrar("mqtt-01", marcas{lectura: base, cierre: base + 8*ms, respuesta: base + 9*ms})
	tr.registrar("mqtt-01", marcas{lectura: tsMinimo, cola: base, cierre: base, respuesta: base})

	f := leerLatencias(t, tr)["mqtt-01"]
	unica(t, "total", f.Total, 9)
	unica(t, "cierre a 204", f.CierreA204, 1)
	if len(f.LecturaACola.Casillas) != 0 || len(f.ColaACierre.Casillas) != 0 || f.SinMarcaCola != 1 || f.FueraDeRango != 1 {
		t.Fatalf("%+v", f)
	}
}

// El procesador registra los tramos recién con el 204: una escritura fallida
// no deja observaciones. La marca de la cola es la hora del mensaje.
func TestElProcesadorRegistraTramosConEl204(t *testing.T) {
	codigo := http.StatusServiceUnavailable
	f := &influxFalso{responder: func(string) int { return codigo }}
	p := nuevoProcesador(f.servidor(t).URL)
	p.tramos = nuevosTramos()
	var acks atomic.Int64
	ms := lote(&acks, evt("compresor-1", `"valor":1,"timestamp":1794830400250000000`))
	ms[0].guardado = time.Now().Add(-500 * time.Millisecond)

	p.procesar(comoMsgs(ms), time.Now())
	if r := leerLatencias(t, p.tramos); len(r) != 0 {
		t.Fatalf("una escritura fallida dejó observaciones: %+v", r)
	}

	codigo = http.StatusNoContent
	p.procesar(comoMsgs(ms), time.Now())
	r := leerLatencias(t, p.tramos)["mqtt-01"]
	if n := len(r.ColaACierre.Casillas); n < 501 || r.SinMarcaCola != 0 {
		t.Fatalf("de la cola al cierre tenían que pasar al menos 500 ms: %d casillas, sin marca %d", n, r.SinMarcaCola)
	}
}
