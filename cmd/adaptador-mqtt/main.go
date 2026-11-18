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
// a suscribir y verifica que el broker aceptó cada topic.
//
// Si el núcleo no responde, las lecturas esperan en un buffer acotado en
// memoria; lleno, se descartan y se cuentan (paquete envio). Hasta A10 los
// contadores se escriben en el log; después se publican en NATS (A4, 4.8).
//
// Configuración por variable de entorno:
//
//	CONFIG            archivo YAML del adaptador (por defecto /etc/adaptador/mqtt-01.yaml)
//	NUCLEO_URL        dirección del núcleo (por defecto http://nucleo:8080)
//	CAPACIDAD_BUFFER  lecturas pendientes como máximo (por defecto 10000)
package main

import (
	"context"
	"log"
	"net/url"
	"os"
	"os/signal"
	"strconv"
	"sync/atomic"
	"syscall"
	"time"

	"github.com/eclipse/paho.golang/autopaho"
	"github.com/eclipse/paho.golang/paho"

	"github.com/Mind-fever/Industrial-telemetry-data-pipeline/internal/envio"
)

const (
	timeoutNucleo       = 2 * time.Second // tiempo máximo de una petición al núcleo
	reintentoNucleo     = 1 * time.Second // espera entre intentos fallidos al núcleo
	esperaReconexion    = 2 * time.Second // espera entre intentos de conexión al broker
	timeoutSuscripcion  = 5 * time.Second
	periodoContadores   = 10 * time.Second
	keepAliveSegundos   = 20
	qosSuscripcion      = 1 // "al menos una vez", como publica el simulador
	maximoQoSConcedible = 0x02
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

	ctx, cancelar := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer cancelar()
	terminado := make(chan struct{})
	go func() {
		a.enviador.Ejecutar(ctx)
		close(terminado)
	}()

	var sinConexion atomic.Bool // para registrar solo el primer intento fallido de una racha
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
			// OnConnectionUp no puede bloquear: la suscripción va en otra gorrutina.
			go suscribir(ctx, cm, cfg.Topics)
		},
		OnConnectionDown: func() bool {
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

	informe := time.NewTicker(periodoContadores)
	defer informe.Stop()
	for {
		select {
		case <-informe.C:
			a.informar()
		case <-ctx.Done():
			apagado, cancelarApagado := context.WithTimeout(context.Background(), 2*time.Second)
			cm.Disconnect(apagado)
			cancelarApagado()
			<-terminado
			a.informar() // pendientes: lecturas que el núcleo no llegó a confirmar
			log.Print("adaptador detenido")
			return
		}
	}
}

// suscribir pide los topics al broker y verifica la respuesta de cada uno. Un
// código de razón mayor que 2 es un rechazo (MQTT 5.0, SUBACK). Si falla, queda
// en el log: el adaptador no recibe nada de ese topic hasta la próxima conexión.
func suscribir(ctx context.Context, cm *autopaho.ConnectionManager, topics []string) {
	pedido := &paho.Subscribe{}
	for _, t := range topics {
		pedido.Subscriptions = append(pedido.Subscriptions, paho.SubscribeOptions{Topic: t, QoS: qosSuscripcion})
	}
	subCtx, cancelar := context.WithTimeout(ctx, timeoutSuscripcion)
	defer cancelar()
	suback, err := cm.Subscribe(subCtx, pedido)
	if err != nil {
		log.Printf("suscripción fallida: %v", err)
		return
	}
	aceptados := 0
	for i, codigo := range suback.Reasons {
		if codigo > maximoQoSConcedible {
			log.Printf("el broker rechazó la suscripción a %s (código %#02x)", topics[i], codigo)
			continue
		}
		aceptados++
	}
	log.Printf("suscripción aceptada por el broker: %d de %d topics", aceptados, len(topics))
}

// informar escribe los contadores acumulados en el log.
func (a *adaptador) informar() {
	log.Printf("recibidos=%d leidas=%d enviadas=%d rechazadas=%d descartadas=%d pendientes=%d",
		a.recibidos.Load(), a.leidas.Load(), a.c.Enviadas.Load(), a.c.Rechazadas.Load(),
		a.c.Descartadas.Load(), a.enviador.Pendientes())
}

func variable(nombre, porDefecto string) string {
	if v := os.Getenv(nombre); v != "" {
		return v
	}
	return porDefecto
}
