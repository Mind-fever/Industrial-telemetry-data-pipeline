package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"sync/atomic"
	"time"

	"github.com/nats-io/nats.go"
	"github.com/nats-io/nats.go/jetstream"

	"github.com/Mind-fever/Industrial-telemetry-data-pipeline/internal/evento"
)

// Stream de telemetría. El núcleo es su único dueño: lo crea o lo actualiza al
// arrancar, porque sus propiedades son parte del contrato 204/503 con los
// adaptadores. La persistencia (A10) solo crea su consumidor y nunca lo
// reconfigura.
const (
	nombreStream   = "TELEMETRIA"
	prefijoSubject = "telemetria." // un subject por fuente: telemetria.modbus-01
	ventanaDedup   = 2 * time.Minute
)

// errAlmacenamiento es el código de error de JetStream cuando el stream no
// pudo guardar el mensaje. Es genérico: el stream lleno es solo uno de sus
// casos, y se reconoce por la descripción (observada en la prueba de A4 y en
// la verificación de A9). Otro 10077 es un fallo de publicación cualquiera.
const (
	errAlmacenamiento = 10077
	descripcionLimite = "maximum bytes exceeded"
)

// resultado de una publicación, tal como lo necesita el servidor para elegir
// la respuesta y el contador.
type resultado int

const (
	publicado   resultado = iota // PubAck de un mensaje nuevo: 204
	duplicado                    // PubAck con Duplicate: 204, ya estaba publicado
	streamLleno                  // JetStream rechazó por falta de espacio: 503
	fallo                        // cualquier otro problema: 503, la causa va en el error
)

// publicador publica un evento y espera la respuesta de JetStream. Es una
// interfaz solo para poder probar el servidor sin un NATS real.
type publicador interface {
	publicar(evento.Evento) (resultado, error)
}

// publicadorJetStream es la implementación real.
type publicadorJetStream struct {
	js     jetstream.JetStream
	espera time.Duration // tiempo máximo hasta el PubAck
	// conectado lo mantiene main con los avisos de desconexión y reconexión
	// de nats.go. Hace falta porque, mientras nats.go intenta reconectar,
	// retiene su mutex y PublishMsg queda esperándolo sin mirar el contexto
	// (en la verificación, 8 s con NATS detenido). Con el aviso, el núcleo
	// responde 503 en el acto. Si una publicación empieza justo antes del
	// aviso, puede quedar bloqueada hasta que termine el intento de conexión:
	// el adaptador la reintenta al vencer sus 2 s.
	conectado *atomic.Bool
}

// crearStream crea o actualiza el stream de telemetría (A4, 4.6, y Notas para
// la Fase III): cola de trabajo en disco, que rechaza lo nuevo al llenarse y
// deduplica por Nats-Msg-Id. Devuelve la configuración efectiva que quedó en
// el servidor, que es la que vale para las mediciones.
func crearStream(ctx context.Context, js jetstream.JetStream, maxBytes int64) (jetstream.StreamConfig, error) {
	s, err := js.CreateOrUpdateStream(ctx, jetstream.StreamConfig{
		Name:       nombreStream,
		Subjects:   []string{prefijoSubject + ">"},
		Retention:  jetstream.WorkQueuePolicy,
		Storage:    jetstream.FileStorage,
		Discard:    jetstream.DiscardNew,
		MaxBytes:   maxBytes,
		Duplicates: ventanaDedup,
	})
	if err != nil {
		return jetstream.StreamConfig{}, err
	}
	return s.CachedInfo().Config, nil
}

// publicar envía el evento con su Nats-Msg-Id y espera el PubAck. El núcleo
// no reintenta: quien reintenta es el adaptador, con la misma lectura y por lo
// tanto el mismo Nats-Msg-Id (A4, 4.4). Por eso se apagan los reintentos que
// nats.go v1.47.0 hace por su cuenta ante "no responders" (dos más, cada
// 250 ms, por defecto).
func (p *publicadorJetStream) publicar(ev evento.Evento) (resultado, error) {
	datos, err := json.Marshal(ev)
	if err != nil {
		return fallo, fmt.Errorf("no se pudo codificar el evento: %w", err)
	}
	if !p.conectado.Load() {
		return fallo, errors.New("sin conexión con NATS, no salió: el cliente está reconectando")
	}
	msg := &nats.Msg{Subject: prefijoSubject + ev.Fuente, Data: datos}

	// Contexto propio y no el de la petición HTTP: el resultado lo decide
	// JetStream, no que el adaptador corte la conexión.
	ctx, cancelar := context.WithTimeout(context.Background(), p.espera)
	defer cancelar()
	ack, err := p.js.PublishMsg(ctx, msg, jetstream.WithMsgID(ev.ID()), jetstream.WithRetryAttempts(0))
	if err == nil {
		if ack.Duplicate {
			return duplicado, nil
		}
		return publicado, nil
	}
	return clasificar(err)
}

// clasificar traduce el error de la publicación en un resultado y una causa
// legible para el log. La diferencia importa para interpretar el 503:
//
//   - Stream lleno: JetStream respondió que no lo guardó por el límite de
//     tamaño.
//   - Sin confirmación: el mensaje pudo haber salido y JetStream pudo haberlo
//     guardado; el resultado es incierto. Incluye la conexión cerrada mientras
//     se esperaba el PubAck (nats.go v1.47.0, context.go, devuelve
//     ErrConnectionClosed también después del envío). El reintento del
//     adaptador lleva el mismo Nats-Msg-Id y queda deduplicado dentro de la
//     ventana.
//   - No salió: el cliente detectó la desconexión antes de enviar (el buffer de
//     reconexión está apagado) o no había ningún stream para el subject.
func clasificar(err error) (resultado, error) {
	var apiErr *jetstream.APIError
	switch {
	case errors.As(err, &apiErr) && apiErr.ErrorCode == errAlmacenamiento &&
		strings.Contains(apiErr.Description, descripcionLimite):
		return streamLleno, fmt.Errorf("stream lleno: %w", err)
	case errors.Is(err, context.DeadlineExceeded), errors.Is(err, nats.ErrTimeout),
		errors.Is(err, nats.ErrConnectionClosed):
		return fallo, fmt.Errorf("sin confirmación de JetStream, resultado incierto (pudo haberlo guardado): %w", err)
	case errors.Is(err, nats.ErrReconnectBufExceeded),
		errors.Is(err, nats.ErrConnectionReconnecting), errors.Is(err, nats.ErrConnectionDraining):
		return fallo, fmt.Errorf("sin conexión con NATS, no salió: %w", err)
	case errors.Is(err, jetstream.ErrNoStreamResponse):
		return fallo, fmt.Errorf("ningún stream respondió, no se guardó: %w", err)
	default:
		return fallo, err
	}
}
