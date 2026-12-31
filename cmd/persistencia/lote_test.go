package main

import (
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/nats-io/nats.go/jetstream"
)

// msgFalso reemplaza un mensaje de JetStream: guarda qué decisión tomó el
// procesador. Los métodos que no se usan quedan en la interfaz embebida.
type msgFalso struct {
	jetstream.Msg
	datos    []byte
	seq      uint64
	entregas uint64
	guardado time.Time     // hora en que JetStream guardó el mensaje; cero si no se fija
	acks     *atomic.Int64 // compartido por el lote, para comprobar el orden
	errAck   error
	errTerm  error

	decision string // "ack", "nak" o "term"
	motivo   string
}

func (m *msgFalso) Data() []byte    { return m.datos }
func (m *msgFalso) Subject() string { return "telemetria.prueba" }
func (m *msgFalso) Metadata() (*jetstream.MsgMetadata, error) {
	return &jetstream.MsgMetadata{Sequence: jetstream.SequencePair{Stream: m.seq}, NumDelivered: m.entregas, Timestamp: m.guardado}, nil
}
func (m *msgFalso) Ack() error {
	if m.errAck != nil {
		return m.errAck
	}
	m.decision = "ack"
	m.acks.Add(1)
	return nil
}
func (m *msgFalso) NakWithDelay(time.Duration) error { m.decision = "nak"; return nil }
func (m *msgFalso) TermWithReason(r string) error {
	if m.errTerm != nil {
		return m.errTerm
	}
	m.decision, m.motivo = "term", r
	return nil
}

// lote arma mensajes falsos a partir de eventos en JSON.
func lote(acks *atomic.Int64, eventos ...string) []*msgFalso {
	ms := make([]*msgFalso, len(eventos))
	for i, e := range eventos {
		ms[i] = &msgFalso{datos: []byte(e), seq: uint64(i + 1), entregas: 1, acks: acks}
	}
	return ms
}

func comoMsgs(ms []*msgFalso) []jetstream.Msg {
	out := make([]jetstream.Msg, len(ms))
	for i, m := range ms {
		out[i] = m
	}
	return out
}

// escrituraParcial le pide al InfluxDB falso un 400 con el texto de una
// escritura parcial, como el de InfluxDB 1.13.2 (verificación 7 del README).
// Un http.StatusBadRequest a secas es un 400 genérico.
const escrituraParcial = -400

// influxFalso responde a cada petición con la función dada y guarda los
// cuerpos recibidos.
type influxFalso struct {
	mu        sync.Mutex
	cuerpos   []string
	responder func(cuerpo string) int
}

func (f *influxFalso) servidor(t *testing.T) *httptest.Server {
	s := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		b, _ := io.ReadAll(r.Body)
		f.mu.Lock()
		f.cuerpos = append(f.cuerpos, string(b))
		f.mu.Unlock()
		codigo := f.responder(string(b))
		if codigo == escrituraParcial {
			http.Error(w, `{"error":"partial write: dropped 1 points outside retention policy of duration 1h0m0s dropped=1 for database: middleware for retention policy: corta"}`, http.StatusBadRequest)
			return
		}
		if codigo != http.StatusNoContent {
			http.Error(w, `{"error":"respuesta de prueba"}`, codigo)
			return
		}
		w.WriteHeader(codigo)
	}))
	t.Cleanup(s.Close)
	return s
}

func nuevoProcesador(url string) *procesador {
	return &procesador{
		nombre:    "telemetria",
		convertir: pendienteDeEvento,
		w:         nuevoEscritor(url, "middleware", 200*time.Millisecond),
		c:         &contadores{},
		lat:       nuevasLatencias(),
		esperaAck: 30 * time.Second,
		timeout:   200 * time.Millisecond,
		demora:    2 * time.Second,
	}
}

func evt(activo string, resto string) string {
	return `{"fuente":"mqtt-01","activo":"` + activo + `","variable":"presion","unidad":"kPa",` + resto + `}`
}

func decisiones(ms []*msgFalso) []string {
	out := make([]string, len(ms))
	for i, m := range ms {
		out[i] = m.decision
	}
	return out
}

func comparar(t *testing.T, got []string, want ...string) {
	t.Helper()
	if strings.Join(got, ",") != strings.Join(want, ",") {
		t.Fatalf("decisiones %v, se esperaba %v", got, want)
	}
}

// Criterio 1: el ack sale recién después del 204. Mientras InfluxDB atiende la
// petición, ningún evento está confirmado.
func TestAckDespuesDel204(t *testing.T) {
	var acks atomic.Int64
	var acksDuranteLaEscritura int64 = -1
	f := &influxFalso{responder: func(string) int {
		acksDuranteLaEscritura = acks.Load()
		return http.StatusNoContent
	}}
	p := nuevoProcesador(f.servidor(t).URL)
	ms := lote(&acks,
		evt("compresor-1", `"valor":125,"timestamp":1794830400250000000`),
		evt("compresor-2", `"valor":125,"timestamp":1794830400250000001`))

	p.procesar(comoMsgs(ms), time.Now())

	if acksDuranteLaEscritura != 0 {
		t.Fatalf("había %d acks mientras InfluxDB escribía", acksDuranteLaEscritura)
	}
	comparar(t, decisiones(ms), "ack", "ack")
	if len(f.cuerpos) != 1 {
		t.Fatalf("%d peticiones, se esperaba una por lote", len(f.cuerpos))
	}
	want := "telemetria,activo=compresor-1,fuente=mqtt-01,unidad=kPa,variable=presion valor=125 1794830400250000000\n" +
		"telemetria,activo=compresor-2,fuente=mqtt-01,unidad=kPa,variable=presion valor=125 1794830400250000001"
	if f.cuerpos[0] != want {
		t.Fatalf("cuerpo:\n%s\nse esperaba:\n%s", f.cuerpos[0], want)
	}
	if p.c.escritos.Load() != 2 || p.c.escrituras204.Load() != 1 {
		t.Fatalf("escritos=%d escrituras_204=%d", p.c.escritos.Load(), p.c.escrituras204.Load())
	}
	if r := p.lat.resumir()["mqtt-01"]; r.Eventos != 2 {
		t.Fatalf("latencia con %d eventos, se esperaban 2", r.Eventos)
	}
}

// Criterio 3, primera fila: un campo ausente no es un cero. El evento sin
// valor y el sin timestamp reciben Term antes de llamar a InfluxDB; los que
// tienen valor 0 y timestamp 0 se escriben y se confirman.
func TestAusenteNoEsCero(t *testing.T) {
	var acks atomic.Int64
	f := &influxFalso{responder: func(string) int { return http.StatusNoContent }}
	p := nuevoProcesador(f.servidor(t).URL)
	ms := lote(&acks,
		evt("compresor-1", `"timestamp":1794830400250000000`),
		evt("compresor-2", `"valor":0,"timestamp":1794830400250000000`),
		evt("compresor-3", `"valor":1`),
		evt("compresor-4", `"valor":1,"timestamp":0`))

	p.procesar(comoMsgs(ms), time.Now())

	comparar(t, decisiones(ms), "term", "ack", "term", "ack")
	if !strings.Contains(ms[0].motivo, "valor") || !strings.Contains(ms[2].motivo, "timestamp") {
		t.Fatalf("motivos: %q y %q", ms[0].motivo, ms[2].motivo)
	}
	if len(f.cuerpos) != 1 || strings.Count(f.cuerpos[0], "\n") != 1 {
		t.Fatalf("a InfluxDB tenían que llegar solo los dos válidos: %q", f.cuerpos)
	}
	if !strings.Contains(f.cuerpos[0], "valor=0 1794830400250000000") || !strings.Contains(f.cuerpos[0], "valor=1 0") {
		t.Fatalf("cuerpo: %q", f.cuerpos[0])
	}
	if p.c.terminados.Load() != 2 {
		t.Fatalf("terminados=%d", p.c.terminados.Load())
	}
}

// Criterio 3, segunda fila: InfluxDB rechaza el lote (400) aunque los eventos
// cumplen el MDC. El 400 no habilita ningún ack: se aíslan, se confirman los
// que obtienen 204 y el que sigue rechazado queda para reentrega, sin Term.
func TestEscrituraParcialSeAisla(t *testing.T) {
	var acks atomic.Int64
	f := &influxFalso{responder: func(cuerpo string) int {
		if strings.Contains(cuerpo, "compresor-9") {
			return escrituraParcial // hay un punto que no acepta
		}
		return http.StatusNoContent
	}}
	p := nuevoProcesador(f.servidor(t).URL)
	ms := lote(&acks,
		evt("compresor-1", `"valor":1,"timestamp":1`),
		evt("compresor-9", `"valor":2,"timestamp":2`),
		evt("compresor-3", `"valor":3,"timestamp":3`))

	p.procesar(comoMsgs(ms), time.Now())

	comparar(t, decisiones(ms), "ack", "nak", "ack")
	if len(f.cuerpos) != 4 { // el lote y uno por evento
		t.Fatalf("%d peticiones, se esperaban 4", len(f.cuerpos))
	}
	if p.c.terminados.Load() != 0 || p.c.rechazosInflux.Load() != 2 {
		t.Fatalf("terminados=%d rechazos_influx=%d", p.c.terminados.Load(), p.c.rechazosInflux.Load())
	}
}

// Un lote de un solo evento con escritura parcial no se vuelve a escribir para
// aislarlo: queda para reentrega con una sola petición.
func TestLoteDeUnEventoRechazado(t *testing.T) {
	var acks atomic.Int64
	f := &influxFalso{responder: func(string) int { return escrituraParcial }}
	p := nuevoProcesador(f.servidor(t).URL)
	ms := lote(&acks, evt("compresor-9", `"valor":2,"timestamp":2`))

	p.procesar(comoMsgs(ms), time.Now())

	comparar(t, decisiones(ms), "nak")
	if len(f.cuerpos) != 1 || p.c.terminados.Load() != 0 {
		t.Fatalf("%d peticiones, terminados=%d", len(f.cuerpos), p.c.terminados.Load())
	}
}

// Un 400 que no se reconoce como escritura parcial tiene una causa
// desconocida o común a la petición: se devuelve todo el lote con una sola
// petición, sin acks ni Term, y se cuenta aparte de los rechazos parciales.
func TestRechazoGenericoDevuelveElLote(t *testing.T) {
	var acks atomic.Int64
	f := &influxFalso{responder: func(string) int { return http.StatusBadRequest }}
	p := nuevoProcesador(f.servidor(t).URL)
	ms := lote(&acks,
		evt("compresor-1", `"valor":1,"timestamp":1`),
		evt("compresor-2", `"valor":2,"timestamp":2`),
		evt("compresor-3", `"valor":3,"timestamp":3`))

	p.procesar(comoMsgs(ms), time.Now())

	comparar(t, decisiones(ms), "nak", "nak", "nak")
	if len(f.cuerpos) != 1 || acks.Load() != 0 || p.c.terminados.Load() != 0 {
		t.Fatalf("peticiones=%d acks=%d terminados=%d", len(f.cuerpos), acks.Load(), p.c.terminados.Load())
	}
	if p.c.rechazosGenericos.Load() != 1 || p.c.rechazosInflux.Load() != 0 {
		t.Fatalf("rechazos_genericos=%d rechazos_influx=%d", p.c.rechazosGenericos.Load(), p.c.rechazosInflux.Load())
	}
}

// Criterio 3, tercera fila: el lote recibe una escritura parcial, el primer
// evento aislado se escribe y el segundo encuentra un fallo común (5xx) o un
// 400 genérico. Se corta ahí: el confirmado queda confirmado, ese evento y los
// que faltan se conservan para reentrega y nadie recibe Term.
func TestFalloComunCortaElAislamiento(t *testing.T) {
	for nombre, falla := range map[string]int{
		"5xx":          http.StatusInternalServerError,
		"400 generico": http.StatusBadRequest,
	} {
		t.Run(nombre, func(t *testing.T) {
			var acks atomic.Int64
			var peticiones atomic.Int64
			f := &influxFalso{responder: func(string) int {
				switch peticiones.Add(1) {
				case 1:
					return escrituraParcial // el lote
				case 2:
					return http.StatusNoContent // primer evento aislado
				default:
					return falla
				}
			}}
			p := nuevoProcesador(f.servidor(t).URL)
			ms := lote(&acks,
				evt("compresor-1", `"valor":1,"timestamp":1`),
				evt("compresor-2", `"valor":2,"timestamp":2`),
				evt("compresor-3", `"valor":3,"timestamp":3`),
				evt("compresor-4", `"valor":4,"timestamp":4`))

			p.procesar(comoMsgs(ms), time.Now())

			comparar(t, decisiones(ms), "ack", "nak", "nak", "nak")
			if peticiones.Load() != 3 {
				t.Fatalf("%d peticiones: después de la falla no tenía que seguir", peticiones.Load())
			}
			if acks.Load() != 1 || p.c.terminados.Load() != 0 {
				t.Fatalf("acks=%d terminados=%d", acks.Load(), p.c.terminados.Load())
			}
		})
	}
}

// Una redirección no se sigue: si /write redirige a algo que responde 204, el
// lote no se confirma.
func TestRedireccionNoConfirma(t *testing.T) {
	var acks atomic.Int64
	destino := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusNoContent)
	}))
	t.Cleanup(destino.Close)
	origen := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		http.Redirect(w, r, destino.URL+"/ok", http.StatusSeeOther)
	}))
	t.Cleanup(origen.Close)
	p := nuevoProcesador(origen.URL)
	ms := lote(&acks, evt("compresor-1", `"valor":1,"timestamp":1`))

	p.procesar(comoMsgs(ms), time.Now())

	comparar(t, decisiones(ms), "nak")
	if acks.Load() != 0 || p.c.escriturasFallidas.Load() != 1 {
		t.Fatalf("acks=%d escrituras_fallidas=%d", acks.Load(), p.c.escriturasFallidas.Load())
	}
}

// Un fallo común en el lote entero (5xx o timeout) devuelve todo con Nak, sin
// reintentar desde el módulo.
func TestFalloComunDevuelveElLote(t *testing.T) {
	casos := map[string]func(string) int{
		"5xx": func(string) int { return http.StatusServiceUnavailable },
		"timeout": func(string) int {
			time.Sleep(400 * time.Millisecond) // más que el timeout de 200 ms
			return http.StatusNoContent
		},
	}
	for nombre, responder := range casos {
		t.Run(nombre, func(t *testing.T) {
			var acks atomic.Int64
			f := &influxFalso{responder: responder}
			p := nuevoProcesador(f.servidor(t).URL)
			ms := lote(&acks,
				evt("compresor-1", `"valor":1,"timestamp":1`),
				evt("compresor-2", `"valor":2,"timestamp":2`))

			p.procesar(comoMsgs(ms), time.Now())

			comparar(t, decisiones(ms), "nak", "nak")
			if len(f.cuerpos) != 1 {
				t.Fatalf("%d peticiones: el módulo no reintenta", len(f.cuerpos))
			}
		})
	}
}

// Si no queda tiempo antes de que venza la espera de confirmación, el
// aislamiento no empieza: todo queda para reentrega.
func TestAislamientoAcotadoPorLaEsperaDeConfirmacion(t *testing.T) {
	var acks atomic.Int64
	f := &influxFalso{responder: func(string) int { return escrituraParcial }}
	p := nuevoProcesador(f.servidor(t).URL)
	ms := lote(&acks,
		evt("compresor-1", `"valor":1,"timestamp":1`),
		evt("compresor-2", `"valor":2,"timestamp":2`))

	p.procesar(comoMsgs(ms), time.Now().Add(-29*time.Second))

	comparar(t, decisiones(ms), "nak", "nak")
	if len(f.cuerpos) != 1 {
		t.Fatalf("%d peticiones: solo tenía que ir el lote", len(f.cuerpos))
	}
}

// Un error al mandar el ack se cuenta; el evento no cuenta como escrito y
// JetStream lo reentregará.
func TestErrorDeAckSeCuenta(t *testing.T) {
	var acks atomic.Int64
	f := &influxFalso{responder: func(string) int { return http.StatusNoContent }}
	p := nuevoProcesador(f.servidor(t).URL)
	ms := lote(&acks, evt("compresor-1", `"valor":1,"timestamp":1`))
	ms[0].errAck = errors.New("sin conexión")

	p.procesar(comoMsgs(ms), time.Now())

	if p.c.erroresConfirmacion.Load() != 1 || p.c.escritos.Load() != 0 {
		t.Fatalf("errores_confirmacion=%d escritos=%d", p.c.erroresConfirmacion.Load(), p.c.escritos.Load())
	}
}

// Una reentrega se cuenta como tal.
func TestReentregaSeCuenta(t *testing.T) {
	var acks atomic.Int64
	f := &influxFalso{responder: func(string) int { return http.StatusNoContent }}
	p := nuevoProcesador(f.servidor(t).URL)
	ms := lote(&acks, evt("compresor-1", `"valor":1,"timestamp":1`))
	ms[0].entregas = 2

	p.procesar(comoMsgs(ms), time.Now())

	if p.c.reentregas.Load() != 1 || p.c.recibidos.Load() != 1 {
		t.Fatalf("reentregas=%d recibidos=%d", p.c.reentregas.Load(), p.c.recibidos.Load())
	}
}

// Un Term que no se pudo enviar no suma terminados: se cuenta como error de
// confirmación y el mensaje volverá a entregarse.
func TestTermFallidoNoSumaTerminados(t *testing.T) {
	var acks atomic.Int64
	f := &influxFalso{responder: func(string) int { return http.StatusNoContent }}
	p := nuevoProcesador(f.servidor(t).URL)
	ms := lote(&acks, evt("compresor-1", `"timestamp":1`))
	ms[0].errTerm = errors.New("sin conexión")

	p.procesar(comoMsgs(ms), time.Now())

	if p.c.terminados.Load() != 0 || p.c.erroresConfirmacion.Load() != 1 || len(f.cuerpos) != 0 {
		t.Fatalf("terminados=%d errores_confirmacion=%d peticiones=%d",
			p.c.terminados.Load(), p.c.erroresConfirmacion.Load(), len(f.cuerpos))
	}
}

// Con el timestamp mínimo que admite el MDC, la latencia no entra en un
// time.Duration: el evento se escribe y recibe su ack después del 204, y la
// observación queda excluida del resumen.
func TestTimestampMinimoSeEscribeYSeExcluyeDeLaLatencia(t *testing.T) {
	var acks atomic.Int64
	var acksDuranteLaEscritura int64 = -1
	f := &influxFalso{responder: func(string) int {
		acksDuranteLaEscritura = acks.Load()
		return http.StatusNoContent
	}}
	p := nuevoProcesador(f.servidor(t).URL)
	ms := lote(&acks, evt("compresor-1", `"valor":1,"timestamp":-9223372036854775806`))

	p.procesar(comoMsgs(ms), time.Now())

	comparar(t, decisiones(ms), "ack")
	if acksDuranteLaEscritura != 0 {
		t.Fatalf("había %d acks mientras InfluxDB escribía", acksDuranteLaEscritura)
	}
	if r := p.lat.resumir()["mqtt-01"]; r.Eventos != 0 || r.Excluidas != 1 {
		t.Fatalf("resumen %+v: la observación tenía que quedar excluida", r)
	}
}
