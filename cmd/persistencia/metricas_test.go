package main

import (
	"bytes"
	"encoding/json"
	"log"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/Mind-fever/Industrial-telemetry-data-pipeline/internal/metricas"
)

// Un entero mayor que 2^53 llega exacto al punto, como entero.
func TestMuestraConEnteroMayorQue2a53(t *testing.T) {
	v, err := pendienteDeMuestra([]byte(`{"medicion":"contadores","etiquetas":{"componente":"nucleo"},"enteros":{"recibidas":9007199254740993},"timestamp":1794830400000000000}`))
	if err != nil {
		t.Fatal(err)
	}
	want := "contadores,componente=nucleo recibidas=9007199254740993i 1794830400000000000"
	if v.linea != want {
		t.Fatalf("linea:\n%s\nse esperaba:\n%s", v.linea, want)
	}
}

// Cada campo conserva su tipo: un entero lleva i aunque sea chico y un real no
// lo lleva aunque valga 3.
func TestTipoEstablePorCampo(t *testing.T) {
	v, err := pendienteDeMuestra([]byte(`{"medicion":"nats","enteros":{"conexiones":3},"reales":{"cpu":3},"timestamp":5}`))
	if err != nil {
		t.Fatal(err)
	}
	if want := "nats conexiones=3i,cpu=3 5"; v.linea != want {
		t.Fatalf("linea %q, se esperaba %q", v.linea, want)
	}
}

// Lo que no cumple el formato de una muestra se detecta antes de InfluxDB.
func TestMuestrasInvalidas(t *testing.T) {
	casos := map[string]struct{ json, motivo string }{
		"clave con dos tipos": {`{"medicion":"nats","enteros":{"cpu":3},"reales":{"cpu":3},"timestamp":1}`, "un solo tipo"},
		"sin campos":          {`{"medicion":"nats","timestamp":1}`, "no tiene campos"},
		"medición inválida":   {`{"medicion":"Nats","enteros":{"x":1},"timestamp":1}`, "alfabeto"},
		"etiqueta inválida":   {`{"medicion":"nats","etiquetas":{"stream":"TELEMETRIA"},"enteros":{"x":1},"timestamp":1}`, "alfabeto"},
		"campo desconocido":   {`{"medicion":"nats","enteros":{"x":1},"timestamp":1,"otro":1}`, "ilegible"},
		"entero con coma":     {`{"medicion":"nats","enteros":{"x":1.5},"timestamp":1}`, "ilegible"},
		"timestamp mínimo":    {`{"medicion":"nats","enteros":{"x":1},"timestamp":-9223372036854775808}`, "rango"},
		"sin timestamp":       {`{"medicion":"nats","enteros":{"x":1}}`, "no tiene timestamp"},
		"timestamp null":      {`{"medicion":"nats","enteros":{"x":1},"timestamp":null}`, "no tiene timestamp"},
		"medición telemetria": {`{"medicion":"telemetria","enteros":{"x":1},"timestamp":1}`, "mediciones aparte"},
	}
	for nombre, c := range casos {
		t.Run(nombre, func(t *testing.T) {
			_, err := pendienteDeMuestra([]byte(c.json))
			if err == nil || !strings.Contains(err.Error(), c.motivo) {
				t.Fatalf("error %v, se esperaba uno con %q", err, c.motivo)
			}
		})
	}
}

// El procesador de métricas escribe la muestra con su propio timestamp, da
// ack después del 204, Term a la inválida y no registra latencia.
func TestProcesadorDeMetricas(t *testing.T) {
	var acks atomic.Int64
	f := &influxFalso{responder: func(string) int { return http.StatusNoContent }}
	p := nuevoProcesador(f.servidor(t).URL)
	p.nombre, p.convertir, p.lat = "metricas", pendienteDeMuestra, nil
	ms := lote(&acks,
		`{"medicion":"contadores","etiquetas":{"componente":"nucleo"},"enteros":{"recibidas":7},"timestamp":1794830400000000000}`,
		`{"medicion":"contadores","timestamp":1}`)

	p.procesar(comoMsgs(ms), time.Now())

	comparar(t, decisiones(ms), "ack", "term")
	if len(f.cuerpos) != 1 || f.cuerpos[0] != "contadores,componente=nucleo recibidas=7i 1794830400000000000" {
		t.Fatalf("cuerpos %q", f.cuerpos)
	}
}

// natsFalso sirve las respuestas reales de /varz y /jsz guardadas en testdata
// (capturadas del entorno el 18/11/2026).
func natsFalso(t *testing.T) *httptest.Server {
	varz, err := os.ReadFile("testdata/varz.json")
	if err != nil {
		t.Fatal(err)
	}
	jsz, err := os.ReadFile("testdata/jsz.json")
	if err != nil {
		t.Fatal(err)
	}
	s := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/varz":
			w.Write(varz)
		case "/jsz":
			if r.URL.Query().Get("config") != "true" {
				t.Error("/jsz sin config=true no trae max_bytes")
			}
			w.Write(jsz)
		default:
			http.NotFound(w, r)
		}
	}))
	t.Cleanup(s.Close)
	return s
}

func buscar(ms []metricas.Muestra, medicion, etiqueta, valor string) (metricas.Muestra, bool) {
	for _, m := range ms {
		if m.Medicion == medicion && (etiqueta == "" || m.Etiquetas[etiqueta] == valor) {
			return m, true
		}
	}
	return metricas.Muestra{}, false
}

func nuevoTomador(monitoreoURL string) *tomador {
	return &tomador{
		arranque:     42,
		tel:          &contadores{},
		met:          &contadores{},
		lat:          nuevasLatencias(),
		monitoreo:    nuevoMonitoreo(monitoreoURL),
		noPublicadas: func() uint64 { return 0 },
	}
}

// Una sola toma alimenta el log y la muestra de latencia: los dos tienen la
// misma cantidad de observaciones y el mismo p95. La toma siguiente encuentra
// la ventana vacía y no publica latencia.
func TestUnaTomaAlimentaLogYMuestra(t *testing.T) {
	var salida bytes.Buffer
	log.SetOutput(&salida)
	defer log.SetOutput(os.Stderr)
	tm := nuevoTomador(natsFalso(t).URL)
	fin := int64(1794830400000000000)
	for i := 1; i <= 20; i++ {
		tm.lat.registrar("modbus-01", fin, fin-int64(time.Duration(i)*time.Millisecond))
	}

	ms := tm.tomar(fin)

	m, ok := buscar(ms, "latencia", "fuente", "modbus-01")
	if !ok || m.Enteros["eventos"] != 20 || m.Enteros["p95_ns"] != int64(19*time.Millisecond) || m.Timestamp != fin {
		t.Fatalf("muestra de latencia %+v", m)
	}
	if !strings.Contains(salida.String(), "latencia modbus-01: ts=1794830400000000000 eventos=20 excluidas=0 media=11ms p50=10ms p95=19ms") {
		t.Fatalf("log:\n%s", salida.String())
	}
	if _, ok := buscar(tm.tomar(fin+1), "latencia", "", ""); ok {
		t.Fatal("la segunda toma no tenía que traer latencia")
	}
}

// /varz y /jsz reales pasan a muestras con los tipos fijos: la CPU como real
// aunque NATS la mande sin decimales, el resto enteros.
func TestMonitoreoAMuestras(t *testing.T) {
	ms, err := nuevoMonitoreo(natsFalso(t).URL).muestras(7)
	if err != nil {
		t.Fatal(err)
	}
	n, _ := buscar(ms, "nats", "", "")
	if n.Enteros["memoria_bytes"] != 35000320 || n.Reales["cpu"] != 3 || n.Timestamp != 7 {
		t.Fatalf("muestra de nats %+v", n)
	}
	if _, real := n.Reales["memoria_bytes"]; real {
		t.Fatal("memoria_bytes tiene que ser entero")
	}
	s, _ := buscar(ms, "jetstream_stream", "stream", "telemetria")
	if s.Enteros["max_bytes"] != 268435456 || s.Enteros["consumidores"] != 1 {
		t.Fatalf("muestra del stream %+v", s)
	}
	if c, ok := buscar(ms, "jetstream_consumidor", "consumidor", "persistencia"); !ok || c.Etiquetas["stream"] != "telemetria" {
		t.Fatalf("muestra del consumidor %+v", c)
	}
	for _, m := range ms {
		if _, err := pendienteDeMuestra(mustJSON(t, m)); err != nil {
			t.Fatalf("la persistencia rechazaría su propia muestra %s: %v", m.Medicion, err)
		}
	}
}

// Sin monitoreo de NATS, la toma sigue: salen los contadores y se cuenta el
// fallo.
func TestTomaSinMonitoreo(t *testing.T) {
	log.SetOutput(&bytes.Buffer{})
	defer log.SetOutput(os.Stderr)
	tm := nuevoTomador("http://127.0.0.1:1")

	ms := tm.tomar(1)

	c, ok := buscar(ms, "contadores", "stream", "telemetria")
	if !ok || c.Enteros["monitoreo_fallido"] != 1 || c.Enteros["arranque"] != 42 {
		t.Fatalf("contadores %+v", c)
	}
	if _, ok := buscar(ms, "nats", "", ""); ok {
		t.Fatal("sin monitoreo no tenía que haber muestra de nats")
	}
}

func mustJSON(t *testing.T, m metricas.Muestra) []byte {
	t.Helper()
	datos, err := json.Marshal(m)
	if err != nil {
		t.Fatal(err)
	}
	return datos
}

// Un timestamp 0 explícito es válido: no es lo mismo que ausente.
func TestMuestraConTimestampCero(t *testing.T) {
	v, err := pendienteDeMuestra([]byte(`{"medicion":"nats","enteros":{"x":1},"timestamp":0}`))
	if err != nil || v.linea != "nats x=1i 0" {
		t.Fatalf("linea %q, error %v", v.linea, err)
	}
}

// Si todas las observaciones de una ventana quedaron excluidas, la muestra
// lleva eventos=0 y excluidas, sin media ni percentiles en 0.
func TestLatenciaConTodasExcluidas(t *testing.T) {
	l := nuevasLatencias()
	l.registrar("modbus-01", 1794830400000000000, -9223372036854775806)
	ms := muestrasDeLatencia(l.resumir(), 5)
	if len(ms) != 1 || ms[0].Enteros["eventos"] != 0 || ms[0].Enteros["excluidas"] != 1 {
		t.Fatalf("muestras %+v", ms)
	}
	for _, campo := range []string{"media_ns", "p50_ns", "p95_ns", "max_ns"} {
		if _, ok := ms[0].Enteros[campo]; ok {
			t.Fatalf("la muestra no tenía que llevar %s", campo)
		}
	}
}
