package main

import (
	"context"
	"errors"
	"fmt"
	"sync/atomic"
	"testing"
	"time"

	"github.com/eclipse/paho.golang/paho"

	"github.com/Mind-fever/Industrial-telemetry-data-pipeline/internal/envio"
)

var topicsPrueba = func() []string {
	var ts []string
	for n := 1; n <= 10; n++ {
		ts = append(ts, fmt.Sprintf("planta/linea1/compresor-%d", n))
	}
	return ts
}()

// codigos arma los códigos de un SUBACK: diez QoS 1, salvo los indicados.
func codigos(cambios map[int]byte) []byte {
	r := make([]byte, 10)
	for i := range r {
		r[i] = 0x01
		if c, ok := cambios[i]; ok {
			r[i] = c
		}
	}
	return r
}

// TestSuscripcionSinRespuestaSeReintenta: el primer intento vence sin SUBACK y
// el segundo es aceptado, en la misma conexión. Después, una publicación de un
// topic suscrito produce sus tres lecturas.
func TestSuscripcionSinRespuestaSeReintenta(t *testing.T) {
	var intentos atomic.Int32
	pedir := func(ctx context.Context, _ *paho.Subscribe) (*paho.Suback, error) {
		if intentos.Add(1) == 1 {
			<-ctx.Done() // el broker no contesta: vence el tiempo del intento
			return nil, ctx.Err()
		}
		return &paho.Suback{Reasons: codigos(nil)}, nil
	}

	r, ok := suscribirConReintento(context.Background(), pedir, topicsPrueba, 10*time.Millisecond, 20*time.Millisecond)

	if !ok || intentos.Load() != 2 || r != (resumenSuback{qos1: 10}) {
		t.Fatalf("ok %v, intentos %d, resumen %+v; quiero true, 2 y 10 con QoS 1", ok, intentos.Load(), r)
	}

	c := &envio.Contadores{}
	a := &adaptador{
		cfg:      configDe(formatoRFC3339, "presion_bar", "temperatura_c", "en_marcha"),
		c:        c,
		enviador: envio.Nuevo("http://no-se-usa", 10, time.Second, time.Second, c),
	}
	a.procesar("planta/linea1/compresor-1",
		[]byte(`{"ts":"2026-11-16T09:00:01.000-03:00","presion_bar":1.0,"temperatura_c":40,"en_marcha":true}`), time.Now())
	if a.enviador.Pendientes() != 3 {
		t.Errorf("la publicación posterior dejó %d lecturas, quiero 3", a.enviador.Pendientes())
	}
}

func TestSuscripcionTerminaAlCaerLaConexion(t *testing.T) {
	pedir := func(context.Context, *paho.Subscribe) (*paho.Suback, error) {
		return nil, errors.New("conexión perdida")
	}
	ctx, cancelar := context.WithCancel(context.Background())
	terminado := make(chan bool)
	go func() {
		_, ok := suscribirConReintento(ctx, pedir, topicsPrueba, 10*time.Millisecond, 20*time.Millisecond)
		terminado <- ok
	}()

	time.Sleep(30 * time.Millisecond) // algunos intentos fallidos
	cancelar()

	select {
	case ok := <-terminado:
		if ok {
			t.Error("el bucle informó una suscripción que nunca ocurrió")
		}
	case <-time.After(time.Second):
		t.Fatal("el bucle siguió reintentando con la conexión cancelada")
	}
}

// TestSubackConRechazoNoSeReintenta: Paho devuelve el SUBACK junto con un
// error cuando algún topic es rechazado. Se lee el SUBACK y no se reintenta.
func TestSubackConRechazoNoSeReintenta(t *testing.T) {
	var intentos atomic.Int32
	pedir := func(context.Context, *paho.Subscribe) (*paho.Suback, error) {
		intentos.Add(1)
		return &paho.Suback{Reasons: codigos(map[int]byte{9: 0x87})}, errors.New("at least one requested subscription failed")
	}

	r, ok := suscribirConReintento(context.Background(), pedir, topicsPrueba, 10*time.Millisecond, 20*time.Millisecond)

	if !ok || intentos.Load() != 1 || r != (resumenSuback{qos1: 9, rechazados: 1}) {
		t.Errorf("ok %v, intentos %d, resumen %+v; quiero true, 1 y 9 con QoS 1 más 1 rechazado", ok, intentos.Load(), r)
	}
}

func TestSubackConQoS0SeDistingue(t *testing.T) {
	var intentos atomic.Int32
	pedir := func(context.Context, *paho.Subscribe) (*paho.Suback, error) {
		intentos.Add(1)
		return &paho.Suback{Reasons: codigos(map[int]byte{4: 0x00})}, nil
	}

	r, ok := suscribirConReintento(context.Background(), pedir, topicsPrueba, 10*time.Millisecond, 20*time.Millisecond)

	if !ok || intentos.Load() != 1 || r != (resumenSuback{qos1: 9, qos0: 1}) {
		t.Errorf("ok %v, intentos %d, resumen %+v; quiero true, 1 y 9 con QoS 1 más 1 con QoS 0", ok, intentos.Load(), r)
	}
}
