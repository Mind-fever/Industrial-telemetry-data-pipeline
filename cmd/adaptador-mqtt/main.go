// Adaptador MQTT 5.0 (A4, 4.3 y 4.4; A5, 5.2 y 5.3).
//
// Se suscribe a la lista explícita de topics de su fuente, parte cada payload
// en una lectura por campo de medición, convierte el timestamp del payload a
// nanosegundos Unix en UTC y envía las lecturas al núcleo por HTTP. No nombra,
// no escala ni conoce activos: eso lo hace el núcleo con el mapeo de la fuente.
// La decodificación está en payload.go.
//
// La sesión MQTT es limpia y vence al cortarse la conexión: lo que se publica
// mientras el adaptador está desconectado no le llega y no se puede contar
// (límite declarado). En cada conexión, también en las reconexiones, se vuelve
// a suscribir y se lee la respuesta del broker para cada topic (suscripcion.go).
//
// Si el núcleo no responde, las lecturas esperan en un buffer acotado en
// memoria; lleno, se descartan y se cuentan (paquete envio). Los contadores van
// al log y, directo a NATS sin pasar por el núcleo, al stream de métricas cada
// 10 s (A4, 4.8; internal/metricas). El adaptador arranca y adquiere aunque
// NATS no esté.
//
// Configuración por variable de entorno:
//
//	CONFIG            archivo YAML del adaptador (por defecto /etc/adaptador/mqtt-01.yaml)
//	NUCLEO_URL        dirección del núcleo (por defecto http://nucleo:8080)
//	CAPACIDAD_BUFFER  lecturas pendientes como máximo (por defecto 10000)
//	NATS_URL          servidor NATS para las métricas (por defecto nats://nats:4222)
package main

import (
	"context"
	"log"
	"net/url"
	"os"
	"os/signal"
	"strconv"
	"sync"
	"sync/atomic"
	"syscall"
	"time"

	"github.com/eclipse/paho.golang/autopaho"
	"github.com/eclipse/paho.golang/paho"

	"github.com/Mind-fever/Industrial-telemetry-data-pipeline/internal/envio"
	"github.com/Mind-fever/Industrial-telemetry-data-pipeline/internal/metricas"
)

const (
	timeoutNucleo     = 2 * time.Second // tiempo máximo de una petición al núcleo
	reintentoNucleo   = 1 * time.Second // espera entre intentos fallidos al núcleo
	esperaReconexion  = 2 * time.Second // espera entre intentos de conexión al broker
	periodoMetricas   = 10 * time.Second
	keepAliveSegundos = 20
	qosSuscripcion    = 1 // "al menos una vez", como publica el simulador
)

func main() {
	cfg, err := cargarConfiguracion(variable("CONFIG", "/etc/adaptador/mqtt-01.yaml"))
	if err != nil {
		log.Fatalf("configuración: %v", err)
	}
	capacidad, err := strconv.Atoi(variable("CAPACIDAD_BUFFER", "10000"))
	if err != nil || capacidad <= 0 {
		log.Fatalf("CAPACIDAD_BUFFER tiene que ser un entero positivo")
	}
	servidor, err := url.Parse(cfg.Servidor)
	if err != nil {
		log.Fatalf("servidor MQTT inválido: %v", err)
	}

	contadores := &envio.Contadores{}
	nucleo := variable("NUCLEO_URL", "http://nucleo:8080")
	a := &adaptador{
		cfg:      cfg,
		enviador: envio.Nuevo(nucleo, capacidad, timeoutNucleo, reintentoNucleo, contadores),
		c:        contadores,
	}
	log.Printf("adaptador %s: %d topics, campos %v, timestamp %s, hacia %s (buffer de %d)",
		cfg.Fuente, len(cfg.Topics), cfg.Campos, cfg.Timestamp.Formato, nucleo, capacidad)

	componente := "adaptador-" + cfg.Fuente
	conexion, publicar := metricas.ConectarEnSegundoPlano(variable("NATS_URL", "nats://nats:4222"), componente)
	arranque := time.Now().UnixNano()
	// El arranque identifica a este proceso en sus muestras: si cambia, el
	// adaptador se reinició.
	log.Printf("adaptador %s: arranque=%d", componente, arranque)
	var pub *metricas.Publicador
	pub = metricas.Nuevo(metricas.Config{
		Componente: componente,
		Periodo:    periodoMetricas,
		Conectado:  conexion.Conectado,
		Publicar:   publicar,
		Tomar: func(ts int64) []metricas.Muestra {
			return []metricas.Muestra{a.muestra(componente, arranque, pub.NoPublicadas(), ts)}
		},
	})

	ctx, cancelar := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer cancelar()
	pub.Arrancar(ctx)
	terminado := make(chan struct{})
	go func() {
		a.enviador.Ejecutar(ctx)
		close(terminado)
	}()

	var sinConexion atomic.Bool // para registrar solo el primer intento fallido de una racha
	// Cada conexión tiene su propio contexto: al caer, se cancela y termina
	// la suscripción que estuviera en curso.
	var mu sync.Mutex
	cancelarConexion := func() {}
	cm, err := autopaho.NewConnection(ctx, autopaho.ClientConfig{
		ServerUrls: []*url.URL{servidor},
		KeepAlive:  keepAliveSegundos,
		// Sesión limpia con expiración cero: el broker no guarda nada para el
		// adaptador mientras está desconectado.
		CleanStartOnInitialConnection: true,
		SessionExpiryInterval:         0,
		ReconnectBackoff:              func(int) time.Duration { return esperaReconexion },
		OnConnectionUp: func(cm *autopaho.ConnectionManager, _ *paho.Connack) {
			sinConexion.Store(false)
			log.Printf("conectado a %s", cfg.Servidor)
			mu.Lock()
			cancelarConexion() // por si quedó una anterior
			var conexionCtx context.Context
			conexionCtx, cancelarConexion = context.WithCancel(ctx)
			mu.Unlock()
			// OnConnectionUp no puede bloquear: la suscripción va en otra gorrutina.
			go suscribirConReintento(conexionCtx, cm.Subscribe, cfg.Topics, esperaEntreIntentos, timeoutPorSuscripcion)
		},
		OnConnectionDown: func() bool {
			mu.Lock()
			cancelarConexion()
			mu.Unlock()
			log.Print("conexión con el broker perdida, se reintenta")
			return true // seguir intentando
		},
		OnConnectError: func(err error) {
			if !sinConexion.Swap(true) {
				log.Printf("conexión con %s fallida, se reintenta cada %s: %v", cfg.Servidor, esperaReconexion, err)
			}
		},
		ClientConfig: paho.ClientConfig{
			ClientID: cfg.ClienteID,
			OnPublishReceived: []func(paho.PublishReceived) (bool, error){
				func(pr paho.PublishReceived) (bool, error) {
					a.procesar(pr.Packet.Topic, pr.Packet.Payload, time.Now())
					return true, nil
				},
			},
		},
	})
	if err != nil {
		log.Fatalf("cliente MQTT: %v", err)
	}

	<-ctx.Done()
	apagado, cancelarApagado := context.WithTimeout(context.Background(), 2*time.Second)
	cm.Disconnect(apagado)
	cancelarApagado()
	<-terminado
	pub.Final() // pendientes: lecturas que el núcleo no llegó a confirmar
	log.Print("adaptador detenido")
}

// muestra escribe los contadores en el log y arma la muestra con los mismos
// valores. pendientes es un valor instantáneo (lecturas en el buffer), no un
// contador acumulativo, aunque viaje en la misma medición.
func (a *adaptador) muestra(componente string, arranque int64, noPublicadas uint64, ts int64) metricas.Muestra {
	m := metricas.Muestra{
		Medicion:  "contadores",
		Etiquetas: map[string]string{"componente": componente},
		Enteros: map[string]int64{
			"recibidos":              metricas.Entero(a.recibidos.Load()),
			"leidas":                 metricas.Entero(a.leidas.Load()),
			"enviadas":               metricas.Entero(a.c.Enviadas.Load()),
			"rechazadas":             metricas.Entero(a.c.Rechazadas.Load()),
			"descartadas":            metricas.Entero(a.c.Descartadas.Load()),
			"pendientes":             int64(a.enviador.Pendientes()),
			"metricas_no_publicadas": metricas.Entero(noPublicadas),
			"arranque":               arranque,
		},
		Timestamp: ts,
	}
	e := m.Enteros
	log.Printf("recibidos=%d leidas=%d enviadas=%d rechazadas=%d descartadas=%d pendientes=%d metricas_no_publicadas=%d",
		e["recibidos"], e["leidas"], e["enviadas"], e["rechazadas"], e["descartadas"], e["pendientes"], e["metricas_no_publicadas"])
	return m
}

func variable(nombre, porDefecto string) string {
	if v := os.Getenv(nombre); v != "" {
		return v
	}
	return porDefecto
}
