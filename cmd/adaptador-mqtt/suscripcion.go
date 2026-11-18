package main

import (
	"context"
	"log"
	"time"

	"github.com/eclipse/paho.golang/paho"
)

// Códigos de razón del SUBACK de MQTT 5.0: 0x00 concede QoS 0, 0x01 concede
// QoS 1 y 0x80 o más es un rechazo.
const (
	codigoQoS0            = 0x00
	codigoPrimerRechazo   = 0x80
	esperaEntreIntentos   = 2 * time.Second
	timeoutPorSuscripcion = 5 * time.Second
)

// pedirSuscripcion es la firma de ConnectionManager.Subscribe. Recibirla como
// parámetro permite probar el bucle sin un broker real.
type pedirSuscripcion func(context.Context, *paho.Subscribe) (*paho.Suback, error)

// resumenSuback cuenta cómo respondió el broker a cada topic pedido.
type resumenSuback struct {
	qos1, qos0, rechazados int
}

// suscribirConReintento pide los topics hasta obtener un SUBACK. Cada intento
// tiene su propio tiempo máximo. Si un intento termina sin SUBACK (error de
// red o tiempo vencido), espera y vuelve a pedir. Si hubo SUBACK, no reintenta
// aunque traiga rechazos: un rechazo explícito queda en el log hasta la
// próxima conexión. ctx es el de la conexión: al caer la conexión o detenerse
// el proceso se cancela, y el bucle termina, así una reconexión no deja dos
// suscripciones en curso.
func suscribirConReintento(ctx context.Context, pedir pedirSuscripcion, topics []string, espera, timeout time.Duration) (resumenSuback, bool) {
	pedido := &paho.Subscribe{}
	for _, t := range topics {
		pedido.Subscriptions = append(pedido.Subscriptions, paho.SubscribeOptions{Topic: t, QoS: qosSuscripcion})
	}
	for intento := 1; ; intento++ {
		intentoCtx, cancelar := context.WithTimeout(ctx, timeout)
		suback, err := pedir(intentoCtx, pedido)
		cancelar()
		// Paho devuelve el SUBACK junto con un error si algún topic fue
		// rechazado: se lee igual.
		if suback != nil {
			return evaluarSuback(topics, suback), true
		}
		log.Printf("suscripción sin respuesta del broker (intento %d), se reintenta en %s: %v", intento, espera, err)
		select {
		case <-time.After(espera):
		case <-ctx.Done():
			return resumenSuback{}, false
		}
	}
}

// evaluarSuback registra el resultado de cada topic y devuelve el resumen.
func evaluarSuback(topics []string, suback *paho.Suback) resumenSuback {
	var r resumenSuback
	for i, topic := range topics {
		if i >= len(suback.Reasons) {
			log.Printf("el broker no respondió por la suscripción a %s", topic)
			r.rechazados++
			continue
		}
		switch codigo := suback.Reasons[i]; {
		case codigo >= codigoPrimerRechazo:
			log.Printf("el broker rechazó la suscripción a %s (código %#02x)", topic, codigo)
			r.rechazados++
		case codigo == codigoQoS0:
			log.Printf("%s quedó suscrito con QoS 0, inferior al QoS 1 pedido: una pérdida no se reintenta", topic)
			r.qos0++
		default:
			r.qos1++
		}
	}
	log.Printf("suscripción: %d con QoS 1, %d con QoS 0, %d rechazados", r.qos1, r.qos0, r.rechazados)
	return r
}
