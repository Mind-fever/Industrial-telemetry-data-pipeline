package main

import (
	"net/http"
	"net/http/httptest"
	"testing"
	"time"
)

func TestCausaDelAtraso(t *testing.T) {
	s := func(atrasoMs float64, ocupados int) segundo {
		return segundo{AtrasoMaxMs: atrasoMs, OcupadosMax: ocupados}
	}
	casos := []struct {
		nombre string
		ss     []segundo
		want   string
	}{
		{"a tiempo", []segundo{s(5, 3), s(1000, 64)}, ""},
		{"lugares llenos en ese segundo", []segundo{s(5, 3), s(1200, 64)}, "sistema"},
		{"lugares llenos en el anterior", []segundo{s(900, 64), s(1200, 40)}, "sistema"},
		{"lugares libres", []segundo{s(5, 3), s(1200, 63)}, "generador"},
		// Que se llenen después no cambia quién empezó.
		{"se llenan después", []segundo{s(5, 3), s(1200, 10), s(3000, 64)}, "generador"},
		{"se llenaron mucho antes", []segundo{s(5, 64), s(5, 2), s(1200, 2)}, "generador"},
	}
	for _, c := range casos {
		if got := causaDelAtraso(c.ss, 64); got != c.want {
			t.Errorf("%s: %q, se esperaba %q", c.nombre, got, c.want)
		}
	}
}

// Con más lugares, 64 ocupados ya no son todos.
func TestCausaDelAtrasoConMasLugares(t *testing.T) {
	ss := []segundo{{AtrasoMaxMs: 1200, OcupadosMax: 64}}
	if got := causaDelAtraso(ss, 256); got != "generador" {
		t.Fatalf("%q", got)
	}
	ss[0].OcupadosMax = 256
	if got := causaDelAtraso(ss, 256); got != "sistema" {
		t.Fatalf("%q", got)
	}
}

func TestResumenPorSegundo(t *testing.T) {
	inicio := time.Unix(1794830400, 0)
	r := nuevoRegistro(inicio, 64)
	r.envio(inicio.Add(100*time.Millisecond), 2*time.Millisecond, 1)
	r.envio(inicio.Add(1500*time.Millisecond), 7*time.Millisecond, 9)
	for i := 1; i <= 20; i++ {
		r.respuesta(inicio.Add(1500*time.Millisecond), time.Duration(i)*time.Millisecond)
	}
	r.reintento(inicio.Add(1600*time.Millisecond), "503 mensajería no disponible")

	var lineas []any
	r.volcar(func(v any) { lineas = append(lineas, v) }, 2, 2, 2*time.Second)
	if len(lineas) != 4 { // dos segundos, un reintento y el resumen
		t.Fatalf("%d líneas: %v", len(lineas), lineas)
	}
	s := lineas[1].(*segundo)
	if s.Envios != 1 || s.OcupadosMax != 9 || s.RespuestaP50 != 10 || s.RespuestaP95 != 19 || s.RespuestaMax != 20 {
		t.Fatalf("segundo 1: %+v", s)
	}
	fin := lineas[3].(map[string]any)
	if fin["reintentos"] != 1 || fin["atraso_max_ms"] != 7.0 || fin["causa_del_atraso"] != "" {
		t.Fatalf("resumen: %v", fin)
	}
}

// Cada reintento queda con un motivo que se puede leer.
func TestMotivoDelFallo(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		http.Error(w, "mensajería no disponible", http.StatusServiceUnavailable)
	}))
	if c, m := enviar(srv.Client(), srv.URL, nil); c != 503 || m != "503 mensajería no disponible" {
		t.Fatalf("%d %q", c, m)
	}
	srv.Close()
	if c, m := enviar(srv.Client(), srv.URL, nil); c != 0 || len(m) < len("conexión: x") {
		t.Fatalf("%d %q", c, m)
	}
	lento := httptest.NewServer(http.HandlerFunc(func(http.ResponseWriter, *http.Request) { time.Sleep(200 * time.Millisecond) }))
	defer lento.Close()
	if c, m := enviar(&http.Client{Timeout: 20 * time.Millisecond}, lento.URL, nil); c != 0 || m != "sin respuesta en 2 s" {
		t.Fatalf("%d %q", c, m)
	}
}

func TestReparto(t *testing.T) {
	if d, err := direcciones("http://nucleo:8080", ""); err != nil || len(d) != 1 || d[0] != "http://nucleo:8080" {
		t.Fatalf("%v %v", d, err)
	}
	if d, err := direcciones("http://127.0.0.1:8080", "turnos"); err != nil || len(d) != 1 || d[0] != "http://127.0.0.1:8080" {
		t.Fatalf("%v %v", d, err)
	}
	if _, err := direcciones("http://nucleo:8080", "azar"); err == nil {
		t.Fatal("se aceptó un reparto que no existe")
	}
}

// Si el sistema se traba, el generador no termina: al detenerlo tiene que quedar
// lo de cada segundo, y ningún resumen que parezca el de una corrida completa.
func TestCortarEscribeLosSegundosSinResumen(t *testing.T) {
	inicio := time.Now()
	r := nuevoRegistro(inicio, 4)
	r.envio(inicio.Add(2*time.Second), 0, 1)
	var lineas []any
	r.cortar(func(v any) { lineas = append(lineas, v) })
	if len(lineas) != 3 {
		t.Fatalf("escribió %d líneas y eran 3 segundos", len(lineas))
	}
	for i, l := range lineas {
		if s, ok := l.(*segundo); !ok || s.Segundo != i {
			t.Errorf("línea %d: %+v", i, l)
		}
	}
}
