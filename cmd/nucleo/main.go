// Núcleo de procesamiento (A4, 4.3 y 4.4; A5, 5.3 y 5.4).
//
// Recibe por HTTP las lecturas de los adaptadores, una por petición, les aplica
// el mapeo de su fuente (activo, variable, unidad y escala lineal) y publica el
// evento canónico en JetStream con el encabezado Nats-Msg-Id derivado de la
// identidad del evento. Responde 204 recién cuando JetStream confirmó la
// publicación, 422 si la lectura no se puede transformar y 503 si la
// publicación falló.
//
// No reintenta (lo hace el adaptador), no cambia el timestamp y no tiene buffer
// propio: el buffer es el stream. Consumir el stream y escribir en InfluxDB es
// del módulo de persistencia (A10). Los contadores van al log y al stream de
// métricas cada 10 s (A4, 4.8; internal/metricas).
//
// Orden de arranque: mapeos, conexión a NATS, stream y recién después HTTP, así
// el núcleo no acepta lecturas que todavía no podría transformar o publicar.
//
// Configuración por variable de entorno:
//
//	MAPEOS                directorio con los mapeos YAML (por defecto /etc/nucleo/mapeos)
//	NATS_URL              servidor NATS (por defecto nats://nats:4222)
//	ESCUCHA               dirección HTTP (por defecto :8080)
//	METRICAS_INSTANCIA    con "si", las métricas llevan la etiqueta instancia, para distinguir varias copias del núcleo
//	PPROF_ESCUCHA         perfil de CPU, apagado si está vacía (perfil.go); solo acepta 127.0.0.1:PUERTO
//	PPROF_POR_SEGUNDO     muestras por segundo de ese perfil, de 1 a 100 (por defecto 100, las de Go); sin PPROF_ESCUCHA no se usa
//	TELEMETRIA_MAX_BYTES  tamaño máximo del stream en bytes (por defecto 67108864, 64 MiB: un corte de 1 h con la carga del prototipo, medido en A10)
package main

import (
	"context"
	"fmt"
	"log"
	"net/http"
	"os"
	"os/signal"
	"strconv"
	"sync/atomic"
	"syscall"
	"time"

	"github.com/nats-io/nats.go"
	"github.com/nats-io/nats.go/jetstream"

	"github.com/Mind-fever/Industrial-telemetry-data-pipeline/internal/lectura"
	"github.com/Mind-fever/Industrial-telemetry-data-pipeline/internal/metricas"
)

const (
	// esperaPubAck es menor que el timeout de 2 s del adaptador, para que el
	// adaptador reciba un 503 en lugar de quedarse sin respuesta.
	esperaPubAck    = 1 * time.Second
	periodoMetricas = 10 * time.Second
)

func main() {
	dirMapeos := variable("MAPEOS", "/etc/nucleo/mapeos")
	m, err := cargarMapeos(dirMapeos)
	if err != nil {
		log.Fatalf("mapeos: %v", err)
	}
	for fuente, entradas := range m {
		log.Printf("mapeo de %s: %d entradas", fuente, len(entradas))
	}
	maxBytes, err := strconv.ParseInt(variable("TELEMETRIA_MAX_BYTES", "67108864"), 10, 64)
	if err != nil || maxBytes <= 0 {
		log.Fatalf("TELEMETRIA_MAX_BYTES tiene que ser un entero positivo")
	}

	// conectado refleja los avisos de nats.go; lo usan la publicación y la
	// comprobación de salud, que así no esperan el mutex del cliente.
	var conectado atomic.Bool
	nc, err := nats.Connect(variable("NATS_URL", "nats://nats:4222"),
		nats.Name("nucleo"),
		nats.MaxReconnects(-1),
		// Sin buffer de reconexión: una publicación hecha durante una
		// desconexión falla en el acto. Con buffer podría salir más tarde,
		// después de que el núcleo ya respondió 503.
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
	ctx, cancelar := context.WithTimeout(context.Background(), 10*time.Second)
	cfg, err := crearStream(ctx, js, maxBytes)
	cancelar()
	if err != nil {
		log.Fatalf("stream %s: %v", nombreStream, err)
	}
	// Configuración efectiva, la que devuelve el servidor (Fase IV la guarda
	// junto a cada corrida).
	log.Printf("stream %s: subjects=%v retencion=%s almacenamiento=%s descarte=%s max_bytes=%d duplicados=%s",
		cfg.Name, cfg.Subjects, cfg.Retention, cfg.Storage, cfg.Discard, cfg.MaxBytes, cfg.Duplicates)

	// Sin la variable, las métricas son las mismas que en la tesis.
	var instancia string
	if os.Getenv("METRICAS_INSTANCIA") == "si" {
		if instancia, err = os.Hostname(); err != nil {
			log.Fatalf("METRICAS_INSTANCIA: %v", err)
		}
	}

	c := &contadores{}
	arranque := time.Now().UnixNano()
	var pub *metricas.Publicador
	pub = metricas.Nuevo(metricas.Config{
		Componente: "nucleo",
		Periodo:    periodoMetricas,
		// El mismo estado de conexión que usa la publicación de eventos.
		Conectado: conectado.Load,
		Publicar:  metricas.PublicarEnJetStream(js),
		Tomar: func(ts int64) []metricas.Muestra {
			return []metricas.Muestra{muestraDeContadores(c, instancia, arranque, pub.NoPublicadas(), ts)}
		},
	})
	s := &servidor{m: m, pub: &publicadorJetStream{js: js, espera: esperaPubAck, conectado: &conectado}, c: c}
	perfil, err := escucharPerfil(os.Getenv("PPROF_ESCUCHA"))
	if err != nil {
		log.Fatalf("PPROF_ESCUCHA: %v", err)
	}
	if perfil != nil {
		porSegundo, err := frecuenciaPerfil(os.Getenv("PPROF_POR_SEGUNDO"))
		if err != nil {
			log.Fatalf("PPROF_POR_SEGUNDO: %v", err)
		}
		log.Printf("perfil de CPU en %s", perfil.Addr())
		go func() { log.Printf("perfil de CPU: %v", servirPerfil(perfil, porSegundo)) }()
	}
	srv := &http.Server{
		Addr:              variable("ESCUCHA", ":8080"),
		Handler:           rutas(s, conectado.Load),
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       5 * time.Second,
		WriteTimeout:      5 * time.Second,
		IdleTimeout:       60 * time.Second,
	}
	errServidor := make(chan error, 1)
	go func() { errServidor <- srv.ListenAndServe() }()
	log.Printf("núcleo escuchando en %s", srv.Addr)

	apagado, detener := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer detener()
	pub.Arrancar(apagado)
	for {
		select {
		case err := <-errServidor:
			log.Fatalf("servidor HTTP: %v", err)
		case <-apagado.Done():
			// Termina las peticiones en curso antes de cerrar NATS, para que
			// ninguna quede sin su respuesta.
			ctx, cancelar := context.WithTimeout(context.Background(), 5*time.Second)
			if err := srv.Shutdown(ctx); err != nil {
				log.Printf("cierre HTTP: %v", err)
			}
			cancelar()
			pub.Final()
			log.Print("núcleo detenido")
			return
		}
	}
}

// rutas arma el servidor de las lecturas.
func rutas(s *servidor, conectado func() bool) *http.ServeMux {
	mux := http.NewServeMux()
	mux.HandleFunc("POST "+lectura.Ruta, s.recibir)
	mux.HandleFunc("GET /salud", func(w http.ResponseWriter, _ *http.Request) {
		// Sano si puede publicar: sin conexión a NATS, toda lectura daría 503.
		if !conectado() {
			http.Error(w, "sin conexión con NATS", http.StatusServiceUnavailable)
			return
		}
		fmt.Fprintln(w, "ok")
	})
	return mux
}

// muestraDeContadores escribe los contadores acumulados en el log y arma la
// muestra con los mismos valores. Todos los campos son enteros. La etiqueta
// instancia va solo si no está vacía.
func muestraDeContadores(c *contadores, instancia string, arranque int64, noPublicadas uint64, ts int64) metricas.Muestra {
	m := metricas.Muestra{
		Medicion:  "contadores",
		Etiquetas: map[string]string{"componente": "nucleo"},
		Enteros: map[string]int64{
			"recibidas":              metricas.Entero(c.recibidas.Load()),
			"publicadas":             metricas.Entero(c.publicadas.Load()),
			"duplicadas":             metricas.Entero(c.duplicadas.Load()),
			"rechazadas":             metricas.Entero(c.rechazadas.Load()),
			"rechazos_stream":        metricas.Entero(c.rechazosStream.Load()),
			"fallos_publicacion":     metricas.Entero(c.fallosPublicacion.Load()),
			"metricas_no_publicadas": metricas.Entero(noPublicadas),
			"arranque":               arranque,
		},
		Timestamp: ts,
	}
	if instancia != "" {
		m.Etiquetas["instancia"] = instancia
	}
	e := m.Enteros
	log.Printf("recibidas=%d publicadas=%d duplicadas=%d rechazadas=%d rechazos_stream=%d fallos_publicacion=%d metricas_no_publicadas=%d",
		e["recibidas"], e["publicadas"], e["duplicadas"], e["rechazadas"], e["rechazos_stream"], e["fallos_publicacion"], e["metricas_no_publicadas"])
	return m
}

func variable(nombre, porDefecto string) string {
	if v := os.Getenv(nombre); v != "" {
		return v
	}
	return porDefecto
}
