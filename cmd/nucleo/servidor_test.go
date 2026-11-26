package main

import (
	"context"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/nats-io/nats.go"
	"github.com/nats-io/nats.go/jetstream"

	"github.com/Mind-fever/Industrial-telemetry-data-pipeline/internal/evento"
)

// publicadorFalso devuelve un resultado fijo y guarda lo que recibió. Si
// liberar no es nil, espera a que se cierre antes de responder, para simular
// un PubAck demorado.
type publicadorFalso struct {
	res      resultado
	err      error
	llamado  chan struct{}
	liberar  chan struct{}
	recibido []evento.Evento
}

func (p *publicadorFalso) publicar(ev evento.Evento) (resultado, error) {
	p.recibido = append(p.recibido, ev)
	if p.llamado != nil {
		close(p.llamado)
	}
	if p.liberar != nil {
		<-p.liberar
	}
	return p.res, p.err
}

// nuevoServidor usa el mapeo de prueba con los ejemplos de A5, 5.6, no el
// desplegado: estas pruebas son del contrato HTTP y no tienen que cambiar
// cuando se suma o se quita una fuente (A11). Los mapeos desplegados los
// prueba mapeo_test.go.
func nuevoServidor(t *testing.T, p publicador) *servidor {
	t.Helper()
	return &servidor{m: cargar(t, "testdata/ejemplo-a5"), pub: p, c: &contadores{}}
}

func enviar(s *servidor, cuerpo string) *httptest.ResponseRecorder {
	w := httptest.NewRecorder()
	s.recibir(w, httptest.NewRequest(http.MethodPost, "/lecturas", strings.NewReader(cuerpo)))
	return w
}

const lecturaValida = `{"fuente":"mqtt-01","origen":"planta/linea1/compresor-2:presion_bar","valor":1.25,"timestamp":1794830400250000000}`

// El 204 sale recién después de que vuelve la publicación: mientras el PubAck
// está demorado, el handler no respondió.
func TestNoRespondeAntesDelPubAck(t *testing.T) {
	p := &publicadorFalso{res: publicado, llamado: make(chan struct{}), liberar: make(chan struct{})}
	s := nuevoServidor(t, p)
	w := httptest.NewRecorder()
	terminado := make(chan struct{})
	go func() {
		s.recibir(w, httptest.NewRequest(http.MethodPost, "/lecturas", strings.NewReader(lecturaValida)))
		close(terminado)
	}()

	// Si el núcleo responde sin publicar (por ejemplo, un 422), la prueba
	// falla en lugar de quedarse esperando una publicación que no llega.
	select {
	case <-p.llamado:
	case <-terminado:
		t.Fatalf("el núcleo respondió sin publicar: código %d, %q", w.Code, w.Body.String())
	case <-time.After(2 * time.Second):
		t.Fatal("el núcleo no publicó en 2 s")
	}
	select {
	case <-terminado:
		t.Fatal("el núcleo respondió antes de la confirmación de JetStream")
	case <-time.After(50 * time.Millisecond):
	}
	close(p.liberar)
	select {
	case <-terminado:
	case <-time.After(2 * time.Second):
		t.Fatal("el núcleo no respondió en 2 s después de la confirmación")
	}
	if w.Code != http.StatusNoContent {
		t.Fatalf("código %d, se esperaba 204", w.Code)
	}
	ev := p.recibido[0]
	if ev.Valor != 125 || ev.Timestamp != 1794830400250000000 || ev.Unidad != "kPa" {
		t.Fatalf("evento publicado inesperado: %+v", ev)
	}
}

func TestRespuestasSegunLaPublicacion(t *testing.T) {
	casos := []struct {
		nombre string
		res    resultado
		err    error
		codigo int
		cuenta func(*contadores) uint64
	}{
		{"nuevo", publicado, nil, 204, func(c *contadores) uint64 { return c.publicadas.Load() }},
		{"duplicado", duplicado, nil, 204, func(c *contadores) uint64 { return c.duplicadas.Load() }},
		{"stream lleno", streamLleno, errors.New("stream lleno"), 503, func(c *contadores) uint64 { return c.rechazosStream.Load() }},
		{"otro fallo", fallo, errors.New("sin conexión"), 503, func(c *contadores) uint64 { return c.fallosPublicacion.Load() }},
	}
	for _, c := range casos {
		t.Run(c.nombre, func(t *testing.T) {
			s := nuevoServidor(t, &publicadorFalso{res: c.res, err: c.err})
			w := enviar(s, lecturaValida)
			if w.Code != c.codigo {
				t.Fatalf("código %d, se esperaba %d", w.Code, c.codigo)
			}
			if c.cuenta(s.c) != 1 || s.c.recibidas.Load() != 1 {
				t.Fatalf("contadores: %+v", s.c)
			}
		})
	}
}

// Cada forma de lectura no transformable da 422 y no llega a publicarse. El
// motivo de la respuesta tiene que ser el que nombra el caso: si no, el caso
// podría pasar por otra causa (por ejemplo, una fuente sin mapeo).
func TestRechazosDefinitivos(t *testing.T) {
	casos := map[string]struct{ cuerpo, motivo string }{
		"JSON ilegible":           {`{"fuente":`, "unexpected EOF"},
		"datos después":           {lecturaValida + `{}`, "hay datos después del objeto"},
		"falta timestamp":         {`{"fuente":"mqtt-01","origen":"planta/linea1/compresor-2:presion_bar","valor":1.25}`, "falta timestamp"},
		"timestamp null":          {`{"fuente":"mqtt-01","origen":"planta/linea1/compresor-2:presion_bar","valor":1.25,"timestamp":null}`, "falta timestamp"},
		"falta valor":             {`{"fuente":"mqtt-01","origen":"planta/linea1/compresor-2:presion_bar","timestamp":1}`, "falta valor"},
		"campo desconocido":       {`{"fuente":"mqtt-01","origen":"planta/linea1/compresor-2:presion_bar","valor":1.25,"timestamp":1,"unidad":"bar"}`, `unknown field "unidad"`},
		"timestamp con exponente": {`{"fuente":"mqtt-01","origen":"planta/linea1/compresor-2:presion_bar","valor":1.25,"timestamp":1.7948304e18}`, "number 1.7948304e18"},
		"timestamp como texto":    {`{"fuente":"mqtt-01","origen":"planta/linea1/compresor-2:presion_bar","valor":1.25,"timestamp":"1794830400250000000"}`, "cannot unmarshal string"},
		"origen sin mapeo":        {`{"fuente":"mqtt-01","origen":"planta/linea1/compresor-1:vibracion","valor":3,"timestamp":1794830400250000000}`, `el origen "planta/linea1/compresor-1:vibracion" no tiene entrada`},
		"cuerpo enorme":           {`{"fuente":"` + strings.Repeat("x", tamanioMaximo) + `"}`, "request body too large"},
	}
	for nombre, c := range casos {
		t.Run(nombre, func(t *testing.T) {
			p := &publicadorFalso{res: publicado}
			s := nuevoServidor(t, p)
			w := enviar(s, c.cuerpo)
			if w.Code != http.StatusUnprocessableEntity {
				t.Fatalf("código %d, se esperaba 422", w.Code)
			}
			if !strings.Contains(w.Body.String(), c.motivo) {
				t.Fatalf("motivo %q, se esperaba que contuviera %q", w.Body.String(), c.motivo)
			}
			if len(p.recibido) != 0 || s.c.rechazadas.Load() != 1 {
				t.Fatalf("publicados=%d rechazadas=%d", len(p.recibido), s.c.rechazadas.Load())
			}
		})
	}
}

// El timestamp de 19 cifras llega entero al evento, sin pasar por float64
// (que lo redondearía en 128 ns en este ejemplo).
func TestTimestampExacto(t *testing.T) {
	p := &publicadorFalso{res: publicado}
	s := nuevoServidor(t, p)
	w := enviar(s, `{"fuente":"mqtt-01","origen":"planta/linea1/compresor-2:presion_bar","valor":1.25,"timestamp":1794830400250000001}`)
	if len(p.recibido) != 1 {
		t.Fatalf("no se publicó el evento: código %d, %q", w.Code, w.Body.String())
	}
	if got := p.recibido[0].Timestamp; got != 1794830400250000001 {
		t.Fatalf("timestamp %d", got)
	}
}

// Clasificación de los errores que devuelve nats.go al publicar.
func TestClasificarErrores(t *testing.T) {
	lleno := fmt.Errorf("nats: %w", &jetstream.APIError{Code: 503, ErrorCode: errAlmacenamiento, Description: "maximum bytes exceeded"})
	// El mismo código con otra causa no es un stream lleno.
	otroAlmacenamiento := fmt.Errorf("nats: %w", &jetstream.APIError{Code: 503, ErrorCode: errAlmacenamiento, Description: "insufficient storage"})
	casos := []struct {
		err   error
		res   resultado
		causa string
	}{
		{lleno, streamLleno, "stream lleno"},
		{otroAlmacenamiento, fallo, "insufficient storage"},
		{context.DeadlineExceeded, fallo, "resultado incierto"},
		{nats.ErrReconnectBufExceeded, fallo, "no salió"},
		// Puede llegar después del envío, mientras se espera el PubAck.
		{nats.ErrConnectionClosed, fallo, "resultado incierto"},
		{jetstream.ErrNoStreamResponse, fallo, "ningún stream"},
		{errors.New("otra cosa"), fallo, "otra cosa"},
	}
	for _, c := range casos {
		res, err := clasificar(c.err)
		if res != c.res || !strings.Contains(err.Error(), c.causa) {
			t.Errorf("%v: resultado %d, causa %q", c.err, res, err)
		}
	}
}
