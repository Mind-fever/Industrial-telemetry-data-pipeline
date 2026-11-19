// Módulo de persistencia (A4, 4.3 y 4.6; A5, 5.5; A6, 6.4).
//
// Pide eventos al stream de telemetría con un consumidor pull durable, los
// escribe en InfluxDB como puntos de la medición telemetria y confirma cada
// evento recién después de que InfluxDB respondió 204. Si la escritura falla,
// no reintenta: devuelve los eventos con Nak con demora y JetStream los vuelve
// a entregar. Un evento que no cumple el MDC recibe Term y se cuenta.
//
// El stream es del núcleo (A9): la persistencia solo crea o actualiza su
// consumidor y nunca reconfigura el stream. Hasta el paso 2 de A10, los
// contadores y el resumen de latencia se escriben en el log; después se
// publican en el stream de métricas (A4, 4.8).
//
// Configuración por variable de entorno:
//
//	NATS_URL    servidor NATS (por defecto nats://nats:4222)
//	INFLUX_URL  InfluxDB (por defecto http://influxdb:8086)
//	INFLUX_DB   base de datos (por defecto middleware)
//	ESCUCHA     dirección HTTP de /salud (por defecto :8080)
package main

import (
	"context"
	"errors"
	"fmt"
	"log"
	"net/http"
	"os"
	"os/signal"
	"sort"
	"sync/atomic"
	"syscall"
	"time"

	"github.com/nats-io/nats.go"
	"github.com/nats-io/nats.go/jetstream"
)

const (
	streamTelemetria = "TELEMETRIA" // lo crea el núcleo
	consumidor       = "persistencia"

	// tamanoLote es el máximo de eventos por escritura. Con la carga nominal
	// se escribe lo que llegó en esperaLote; durante una recuperación, lotes
	// llenos, para no hacer una petición HTTP por evento.
	tamanoLote = 500
	esperaLote = 100 * time.Millisecond

	// esperaAck es la espera de confirmación del consumidor (la de JetStream
	// por defecto). timeoutEscritura tiene que ser menor (Notas para la Fase
	// III).
	esperaAck        = 30 * time.Second
	timeoutEscritura = 10 * time.Second
	// demoraReentrega es la que se pide con Nak antes de volver a entregar un
	// evento no confirmado.
	demoraReentrega = 2 * time.Second

	periodoInforme = 10 * time.Second
)

func main() {
	var conectado atomic.Bool
	nc, err := nats.Connect(variable("NATS_URL", "nats://nats:4222"),
		nats.Name("persistencia"),
		nats.MaxReconnects(-1),
		// Sin buffer de reconexión: un ack o un pedido de lote hecho sin
		// conexión falla en el acto y queda en el log, en lugar de salir más
		// tarde. Un ack perdido se resuelve con la reentrega.
		nats.ReconnectBufSize(-1),
		nats.DisconnectErrHandler(func(_ *nats.Conn, err error) {
			conectado.Store(false)
			log.Printf("NATS desconectado: %v", err)
		}),
		nats.ReconnectHandler(func(c *nats.Conn) {
			conectado.Store(true)
			log.Printf("NATS reconectado a %s", c.ConnectedUrl())
		}),
	)
	if err != nil {
		log.Fatalf("conexión a NATS: %v", err)
	}
	defer nc.Close()
	conectado.Store(true)
	js, err := jetstream.New(nc)
	if err != nil {
		log.Fatalf("JetStream: %v", err)
	}

	senial, detener := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer detener()

	cons, err := crearConsumidor(senial, js)
	if err != nil {
		log.Fatalf("consumidor %s: %v", consumidor, err)
	}
	// Configuración efectiva, la que devuelve el servidor (Fase IV la guarda
	// junto a cada corrida).
	cfg := cons.CachedInfo().Config
	log.Printf("consumidor %s sobre %s: ack=%s espera_ack=%s max_entregas=%d max_sin_confirmar=%d",
		cfg.Durable, streamTelemetria, cfg.AckPolicy, cfg.AckWait, cfg.MaxDeliver, cfg.MaxAckPending)

	c := &contadores{}
	lat := nuevasLatencias()
	p := &procesador{
		w:         nuevoEscritor(variable("INFLUX_URL", "http://influxdb:8086"), variable("INFLUX_DB", "middleware"), timeoutEscritura),
		c:         c,
		lat:       lat,
		esperaAck: esperaAck,
		timeout:   timeoutEscritura,
		demora:    demoraReentrega,
	}

	mux := http.NewServeMux()
	mux.HandleFunc("GET /salud", func(w http.ResponseWriter, _ *http.Request) {
		// Sano si está conectado a NATS. Una InfluxDB caída no lo hace
		// enfermo: la persistencia tiene que seguir corriendo durante un corte.
		if !conectado.Load() {
			http.Error(w, "sin conexión con NATS", http.StatusServiceUnavailable)
			return
		}
		fmt.Fprintln(w, "ok")
	})
	srv := &http.Server{Addr: variable("ESCUCHA", ":8080"), Handler: mux, ReadHeaderTimeout: 5 * time.Second}
	go func() {
		if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			log.Fatalf("servidor HTTP: %v", err)
		}
	}()

	go func() {
		informe := time.NewTicker(periodoInforme)
		defer informe.Stop()
		for {
			select {
			case <-informe.C:
				informar(c, lat)
			case <-senial.Done():
				return
			}
		}
	}()

	log.Printf("persistencia consumiendo %s en lotes de hasta %d eventos", streamTelemetria, tamanoLote)
	consumir(senial, cons, p)

	// El lote en curso ya terminó: consumir solo vuelve entre lotes.
	informar(c, lat)
	ctx, cancelar := context.WithTimeout(context.Background(), 5*time.Second)
	srv.Shutdown(ctx)
	cancelar()
	log.Print("persistencia detenida")
}

// crearConsumidor crea o actualiza el consumidor durable sobre el stream del
// núcleo, sin tocar el stream. Si el stream todavía no existe (el núcleo no
// arrancó), espera y vuelve a intentar.
func crearConsumidor(ctx context.Context, js jetstream.JetStream) (jetstream.Consumer, error) {
	config := jetstream.ConsumerConfig{
		Durable:       consumidor,
		DeliverPolicy: jetstream.DeliverAllPolicy,
		AckPolicy:     jetstream.AckExplicitPolicy,
		AckWait:       esperaAck,
		// Sin límite de entregas: un mensaje que agota sus entregas queda en
		// el stream y habría que borrarlo a mano (Notas para la Fase III).
		MaxDeliver: -1,
		// Igual al lote: mientras un lote devuelto con Nak espera su demora,
		// sus eventos siguen contando como entregados sin confirmar.
		MaxAckPending: tamanoLote,
	}
	for {
		intento, cancelar := context.WithTimeout(ctx, 10*time.Second)
		cons, err := js.CreateOrUpdateConsumer(intento, streamTelemetria, config)
		cancelar()
		if err == nil {
			return cons, nil
		}
		if !errors.Is(err, jetstream.ErrStreamNotFound) {
			return nil, err
		}
		log.Printf("el stream %s todavía no existe (lo crea el núcleo); se reintenta en 2 s", streamTelemetria)
		select {
		case <-time.After(2 * time.Second):
		case <-ctx.Done():
			return nil, ctx.Err()
		}
	}
}

// consumir pide lotes hasta que llega la señal de terminar. Un lote se procesa
// entero antes de mirar la señal, así ningún evento escrito queda sin su ack
// por el apagado.
func consumir(ctx context.Context, cons jetstream.Consumer, p *procesador) {
	var errAnterior string // para registrar solo los cambios de error
	for ctx.Err() == nil {
		entrega := time.Now()
		lote, err := cons.Fetch(tamanoLote, jetstream.FetchMaxWait(esperaLote))
		if err == nil {
			var msgs []jetstream.Msg
			for m := range lote.Messages() {
				msgs = append(msgs, m)
			}
			if len(msgs) > 0 {
				p.procesar(msgs, entrega)
			}
			err = lote.Error()
		}
		if err != nil {
			if err.Error() != errAnterior {
				log.Printf("pedido de lote: %v; se reintenta cada 1 s", err)
				errAnterior = err.Error()
			}
			time.Sleep(time.Second)
			continue
		}
		if errAnterior != "" {
			log.Print("pedido de lote: funciona otra vez")
			errAnterior = ""
		}
	}
}

// informar escribe los contadores acumulados y el resumen de latencia del
// período en el log.
func informar(c *contadores, lat *latencias) {
	log.Printf("recibidos=%d reentregas=%d escritos=%d escrituras_204=%d escrituras_fallidas=%d rechazos_influx=%d rechazos_genericos=%d terminados=%d errores_confirmacion=%d",
		c.recibidos.Load(), c.reentregas.Load(), c.escritos.Load(), c.escrituras204.Load(),
		c.escriturasFallidas.Load(), c.rechazosInflux.Load(), c.rechazosGenericos.Load(),
		c.terminados.Load(), c.erroresConfirmacion.Load())
	resumen := lat.resumir()
	fuentes := make([]string, 0, len(resumen))
	for f := range resumen {
		fuentes = append(fuentes, f)
	}
	sort.Strings(fuentes)
	for _, f := range fuentes {
		r := resumen[f]
		log.Printf("latencia %s: eventos=%d excluidas=%d media=%s p50=%s p95=%s max=%s",
			f, r.Eventos, r.Excluidas, r.Media.Round(time.Millisecond), r.P50.Round(time.Millisecond),
			r.P95.Round(time.Millisecond), r.Maximo.Round(time.Millisecond))
	}
}

func variable(nombre, porDefecto string) string {
	if v := os.Getenv(nombre); v != "" {
		return v
	}
	return porDefecto
}
