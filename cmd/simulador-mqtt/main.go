// Simulador MQTT del entorno simulado (A4, 4.3).
//
// Publica en Mosquitto, una vez por segundo, un payload JSON por cada uno de los
// diez compresores de la fuente mqtt-01: 10 publicaciones y 30 lecturas por
// segundo, según el supuesto de carga de A2. Cada payload trae su timestamp en
// hora de Argentina (A4, 4.4, y A5, 5.6). Publica con QoS 1, "al menos una vez".
// Solo publica datos válidos: los casos inválidos se prueban en el adaptador.
// El formato del payload está en payload.go.
//
// No forma parte del middleware: no tiene límite de recursos (A6, 6.6).
//
// Configuración por variable de entorno:
//
//	MQTT_SERVIDOR  dirección del broker (por defecto mqtt://mosquitto:1883)
package main

import (
	"context"
	"encoding/json"
	"log"
	"net/url"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/eclipse/paho.golang/autopaho"
	"github.com/eclipse/paho.golang/paho"
)

const (
	periodoPublicacion = 1 * time.Second
	timeoutPublicacion = 2 * time.Second // espera máxima del PUBACK de cada mensaje
)

func main() {
	servidor := os.Getenv("MQTT_SERVIDOR")
	if servidor == "" {
		servidor = "mqtt://mosquitto:1883"
	}
	u, err := url.Parse(servidor)
	if err != nil {
		log.Fatalf("MQTT_SERVIDOR inválido: %v", err)
	}

	ctx, cancelar := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer cancelar()

	cm, err := autopaho.NewConnection(ctx, autopaho.ClientConfig{
		ServerUrls:                    []*url.URL{u},
		KeepAlive:                     20,
		CleanStartOnInitialConnection: true,
		OnConnectionUp: func(*autopaho.ConnectionManager, *paho.Connack) {
			log.Printf("conectado a %s", servidor)
		},
		OnConnectError: func(err error) {
			log.Printf("conexión con %s fallida, se reintenta: %v", servidor, err)
		},
		ClientConfig: paho.ClientConfig{ClientID: "simulador-mqtt-01"},
	})
	if err != nil {
		log.Fatalf("cliente MQTT: %v", err)
	}

	inicio := time.Now()
	log.Printf("simulador MQTT: %d compresores, una publicación por compresor cada %s", compresores, periodoPublicacion)
	ticker := time.NewTicker(periodoPublicacion)
	defer ticker.Stop()
	fallando := false
	for {
		select {
		case t := <-ticker.C:
			err := publicarTodos(ctx, cm, t, inicio)
			// Solo los cambios de estado van al log.
			if err != nil && !fallando {
				log.Printf("falló el intento de publicación; el simulador continúa en el próximo período: %v", err)
				fallando = true
			} else if err == nil && fallando {
				log.Print("publicaciones restablecidas")
				fallando = false
			}
		case <-ctx.Done():
			apagado, cancelarApagado := context.WithTimeout(context.Background(), 2*time.Second)
			cm.Disconnect(apagado)
			cancelarApagado()
			log.Print("simulador MQTT detenido")
			return
		}
	}
}

// publicarTodos publica el payload de cada compresor para el instante t. Si
// una publicación falla, sigue con las demás y devuelve el primer error.
func publicarTodos(ctx context.Context, cm *autopaho.ConnectionManager, t, inicio time.Time) error {
	var primero error
	for n := 1; n <= compresores; n++ {
		payload, err := json.Marshal(mensajeDe(n, t, inicio))
		if err != nil {
			return err
		}
		pubCtx, cancelar := context.WithTimeout(ctx, timeoutPublicacion)
		_, err = cm.Publish(pubCtx, &paho.Publish{QoS: 1, Topic: topic(n), Payload: payload})
		cancelar()
		if err != nil && primero == nil {
			primero = err
		}
	}
	return primero
}
