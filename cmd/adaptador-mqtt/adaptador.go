package main

import (
	"log"
	"strings"
	"sync/atomic"
	"time"

	"github.com/Mind-fever/Industrial-telemetry-data-pipeline/internal/envio"
)

// adaptador procesa cada mensaje recibido y entrega sus lecturas al enviador.
type adaptador struct {
	cfg      configuracion
	enviador *envio.Enviador
	c        *envio.Contadores

	recibidos atomic.Uint64 // mensajes MQTT recibidos
	leidas    atomic.Uint64 // lecturas generadas a partir de los mensajes
}

// procesar decodifica un mensaje y encola sus lecturas. Nunca bloquea: el
// enviador descarta y cuenta si el buffer está lleno. Cuando procesar termina,
// la librería confirma el mensaje al broker (PUBACK de QoS 1), así que la
// confirmación sale después de procesarlo localmente: encolado, rechazado o
// descartado.
func (a *adaptador) procesar(topic string, payload []byte, recepcion time.Time) {
	a.recibidos.Add(1)
	lecturas, rechazos := decodificar(a.cfg, topic, payload, recepcion)

	for _, l := range lecturas {
		a.leidas.Add(1)
		a.enviador.Encolar(l)
	}
	if len(rechazos) == 0 {
		return
	}
	a.c.Rechazadas.Add(uint64(len(rechazos)))
	registrarRechazos(topic, rechazos)
}

// registrarRechazos escribe una línea por motivo, con los campos afectados,
// para que el log diga por qué se rechazó y no solo cuántos.
func registrarRechazos(topic string, rechazos []rechazo) {
	var motivos []string
	campos := map[string][]string{}
	for _, r := range rechazos {
		if _, visto := campos[r.Motivo]; !visto {
			motivos = append(motivos, r.Motivo)
		}
		campos[r.Motivo] = append(campos[r.Motivo], r.Campo)
	}
	for _, m := range motivos {
		log.Printf("%s: %d campos rechazados [%s]: %s", topic, len(campos[m]), strings.Join(campos[m], " "), m)
	}
}
