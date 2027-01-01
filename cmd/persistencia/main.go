// Módulo de persistencia (A4, 4.3, 4.6 y 4.8; A5, 5.5; A6, 6.4 y 6.5).
//
// Consume dos streams con consumidores pull durables y escribe en InfluxDB:
//
//   - TELEMETRIA (del núcleo, A9): cada evento es un punto de la medición
//     telemetria. La persistencia solo crea su consumidor y nunca reconfigura
//     el stream.
//   - METRICAS (de la persistencia, que es su consumidora): cada muestra es un
//     punto de su medición, con el timestamp de la muestra.
//
// Cada mensaje se confirma recién después de que InfluxDB respondió 204. Si la
// escritura falla, no reintenta: devuelve los mensajes con Nak con demora y
// JetStream los vuelve a entregar. Lo que no cumple su formato recibe Term.
//
// Corren rutinas separadas: el consumo de telemetría, el de métricas, la toma
// de muestras cada 10 s (contadores, latencia, /varz y /jsz) y su
// publicación. Si la escritura de telemetría queda bloqueada, las muestras se
// siguen tomando.
//
// GET /latencias responde los histogramas de latencia por fuente y por tramo,
// acumulados desde el arranque (histograma.go). Los usan los ensayos de v2.
//
// Configuración por variable de entorno:
//
//	NATS_URL            servidor NATS (por defecto nats://nats:4222)
//	NATS_MONITOREO      monitoreo HTTP de NATS (por defecto http://nats:8222)
//	DESTINO             base de destino: influx (por defecto) o timescale
//	TIMESCALE_URL       conexión a TimescaleDB, solo con DESTINO=timescale
//	INFLUX_URL          InfluxDB (por defecto http://influxdb:8086)
//	INFLUX_DB           base de datos (por defecto middleware)
//	ESPERA_LOTE         espera para juntar un lote de telemetría, de 1ms a 1s (por defecto 100ms)
//	METRICAS_MAX_BYTES  tamaño máximo del stream de métricas (por defecto 16777216, 16 MiB)
//	ESCUCHA             dirección HTTP de /salud y /latencias (por defecto :8080)
package main

import (
	"context"
	"errors"
	"fmt"
	"log"
	"net/http"
	"os"
	"os/signal"
	"strconv"
	"sync"
	"sync/atomic"
	"syscall"
	"time"

	"github.com/nats-io/nats.go"
	"github.com/nats-io/nats.go/jetstream"

	"github.com/Mind-fever/Industrial-telemetry-data-pipeline/internal/metricas"
)

const (
	streamTelemetria     = "TELEMETRIA" // lo crea el núcleo
	consumidorTelemetria = "persistencia"
	consumidorMetricas   = "persistencia-metricas"

	// maxLote es el máximo de mensajes por escritura. Con la carga nominal
	// se escribe lo que llegó en la espera del lote; durante una recuperación,
	// lotes llenos, para no hacer una petición HTTP por mensaje.
	maxLote = 500
	// esperaLote es la espera por defecto. ESPERA_LOTE la cambia solo para la
	// telemetría: en las métricas, esperar menos suma pedidos y no mejora nada.
	esperaLote = 100 * time.Millisecond
	// maxEsperaLote acota ESPERA_LOTE: la espera del lote más una escritura
	// tienen que terminar mucho antes que la espera de confirmación.
	maxEsperaLote = time.Second

	// esperaAck es la espera de confirmación de los consumidores (la de
	// JetStream por defecto). timeoutEscritura tiene que ser menor (Notas
	// para la Fase III).
	esperaAck        = 30 * time.Second
	timeoutEscritura = 10 * time.Second
	// demoraReentrega es la que se pide con Nak antes de volver a entregar un
	// mensaje no confirmado.
	demoraReentrega = 2 * time.Second

	periodoMetricas = 10 * time.Second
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
	// Sin RetryOnFailedConnect, Connect vuelve solo con la conexión hecha.
	conectado.Store(true)
	js, err := jetstream.New(nc)
	if err != nil {
		log.Fatalf("JetStream: %v", err)
	}
	maxMetricas, err := strconv.ParseInt(variable("METRICAS_MAX_BYTES", "16777216"), 10, 64)
	if err != nil || maxMetricas <= 0 {
		log.Fatalf("METRICAS_MAX_BYTES tiene que ser un entero positivo")
	}

	esperaTelemetria, err := leerEsperaLote(variable("ESPERA_LOTE", esperaLote.String()))
	if err != nil {
		log.Fatal(err)
	}

	apagado, detener := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer detener()

	ctx, cancelar := context.WithTimeout(apagado, 10*time.Second)
	cfgMetricas, err := crearStreamMetricas(ctx, js, maxMetricas)
	cancelar()
	if err != nil {
		log.Fatalf("stream %s: %v", streamMetricas, err)
	}
	// Configuración efectiva, la que devuelve el servidor (Fase IV la guarda
	// junto a cada corrida).
	log.Printf("stream %s: subjects=%v retencion=%s almacenamiento=%s descarte=%s max_bytes=%d",
		cfgMetricas.Name, cfgMetricas.Subjects, cfgMetricas.Retention, cfgMetricas.Storage, cfgMetricas.Discard, cfgMetricas.MaxBytes)

	consTel, err := crearConsumidor(apagado, js, streamTelemetria, consumidorTelemetria)
	if err != nil {
		log.Fatalf("consumidor %s: %v", consumidorTelemetria, err)
	}
	consMet, err := crearConsumidor(apagado, js, streamMetricas, consumidorMetricas)
	if err != nil {
		log.Fatalf("consumidor %s: %v", consumidorMetricas, err)
	}

	w, err := elegirEscritor()
	if err != nil {
		log.Fatal(err)
	}
	lat := nuevasLatencias()
	tr := nuevosTramos()
	pTel := &procesador{nombre: "telemetria", convertir: pendienteDeEvento, w: w, c: &contadores{}, lat: lat, tramos: tr,
		esperaAck: esperaAck, timeout: timeoutEscritura, demora: demoraReentrega}
	pMet := &procesador{nombre: "metricas", convertir: pendienteDeMuestra, w: w, c: &contadores{},
		esperaAck: esperaAck, timeout: timeoutEscritura, demora: demoraReentrega}

	t := &tomador{
		arranque:  time.Now().UnixNano(),
		tel:       pTel.c,
		met:       pMet.c,
		lat:       lat,
		monitoreo: nuevoMonitoreo(variable("NATS_MONITOREO", "http://nats:8222")),
	}
	pub := metricas.Nuevo(metricas.Config{
		Componente: "persistencia",
		Periodo:    periodoMetricas,
		Conectado:  conectado.Load,
		Publicar:   metricas.PublicarEnJetStream(js),
		Tomar:      t.tomar,
	})
	t.noPublicadas = pub.NoPublicadas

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
	mux.Handle("GET /latencias", tr)
	srv := &http.Server{Addr: variable("ESCUCHA", ":8080"), Handler: mux, ReadHeaderTimeout: 5 * time.Second}
	go func() {
		if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			log.Fatalf("servidor HTTP: %v", err)
		}
	}()

	pub.Arrancar(apagado)
	log.Printf("persistencia consumiendo %s (espera %s) y %s (espera %s) en lotes de hasta %d mensajes",
		streamTelemetria, esperaTelemetria, streamMetricas, esperaLote, maxLote)
	var wg sync.WaitGroup
	wg.Add(1)
	go func() {
		defer wg.Done()
		consumir(apagado, consMet, pMet, esperaLote)
	}()
	consumir(apagado, consTel, pTel, esperaTelemetria)
	wg.Wait()

	// Los lotes en curso ya terminaron: consumir solo vuelve entre lotes.
	pub.Final()
	ctx, cancelar = context.WithTimeout(context.Background(), 5*time.Second)
	srv.Shutdown(ctx)
	cancelar()
	log.Print("persistencia detenida")
}

// elegirEscritor arma la escritura de la base elegida con DESTINO. No se
// conecta: la persistencia tiene que poder arrancar con la base caída.
func elegirEscritor() (escritor, error) {
	switch d := variable("DESTINO", "influx"); d {
	case "influx":
		return nuevoEscritor(variable("INFLUX_URL", "http://influxdb:8086"), variable("INFLUX_DB", "middleware"), timeoutEscritura), nil
	case "timescale":
		return nuevoEscritorTimescale(os.Getenv("TIMESCALE_URL"), timeoutEscritura)
	default:
		return nil, fmt.Errorf("DESTINO %q desconocido: influx o timescale", d)
	}
}

// crearConsumidor crea o actualiza un consumidor durable sobre un stream, sin
// tocar el stream. Si el stream todavía no existe (el de telemetría lo crea el
// núcleo), espera y vuelve a intentar.
func crearConsumidor(ctx context.Context, js jetstream.JetStream, stream, durable string) (jetstream.Consumer, error) {
	config := jetstream.ConsumerConfig{
		Durable:       durable,
		DeliverPolicy: jetstream.DeliverAllPolicy,
		AckPolicy:     jetstream.AckExplicitPolicy,
		AckWait:       esperaAck,
		// Sin límite de entregas: un mensaje que agota sus entregas queda en
		// el stream y habría que borrarlo a mano (Notas para la Fase III).
		MaxDeliver: -1,
		// Igual al lote: mientras un lote devuelto con Nak espera su demora,
		// sus mensajes siguen contando como entregados sin confirmar.
		MaxAckPending: maxLote,
	}
	for {
		intento, cancelar := context.WithTimeout(ctx, 10*time.Second)
		cons, err := js.CreateOrUpdateConsumer(intento, stream, config)
		cancelar()
		if err == nil {
			// Configuración efectiva, la que devuelve el servidor.
			c := cons.CachedInfo().Config
			log.Printf("consumidor %s sobre %s: ack=%s espera_ack=%s max_entregas=%d max_sin_confirmar=%d",
				c.Durable, stream, c.AckPolicy, c.AckWait, c.MaxDeliver, c.MaxAckPending)
			return cons, nil
		}
		if !errors.Is(err, jetstream.ErrStreamNotFound) {
			return nil, err
		}
		log.Printf("el stream %s todavía no existe; se reintenta en 2 s", stream)
		select {
		case <-time.After(2 * time.Second):
		case <-ctx.Done():
			return nil, ctx.Err()
		}
	}
}

// leerEsperaLote exige una duración con unidad ("20ms"): un número solo podría
// leerse como milisegundos o como nanosegundos.
func leerEsperaLote(texto string) (time.Duration, error) {
	d, err := time.ParseDuration(texto)
	if err != nil || d < time.Millisecond || d > maxEsperaLote {
		return 0, fmt.Errorf("ESPERA_LOTE %q: tiene que ser una duración entre 1ms y %s, por ejemplo 20ms", texto, maxEsperaLote)
	}
	return d, nil
}

// consumir pide lotes hasta que llega la señal de terminar. Un lote se procesa
// entero antes de mirar la señal, así ningún mensaje escrito queda sin su ack
// por el apagado.
func consumir(ctx context.Context, cons jetstream.Consumer, p *procesador, espera time.Duration) {
	var errAnterior string // para registrar solo los cambios de error
	for ctx.Err() == nil {
		entrega := time.Now()
		lote, err := cons.Fetch(maxLote, jetstream.FetchMaxWait(espera))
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
				log.Printf("%s: pedido de lote: %v; se reintenta cada 1 s", p.nombre, err)
				errAnterior = err.Error()
			}
			time.Sleep(time.Second)
			continue
		}
		if errAnterior != "" {
			log.Printf("%s: pedido de lote: funciona otra vez", p.nombre)
			errAnterior = ""
		}
	}
}

func variable(nombre, porDefecto string) string {
	if v := os.Getenv(nombre); v != "" {
		return v
	}
	return porDefecto
}
