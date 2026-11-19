package main

import (
	"encoding/json"
	"math"
	"testing"

	"github.com/Mind-fever/Industrial-telemetry-data-pipeline/internal/lectura"
)

func cargar(t *testing.T, dir string) mapeos {
	t.Helper()
	m, err := cargarMapeos(dir)
	if err != nil {
		t.Fatal(err)
	}
	return m
}

// Los dos ejemplos de A5, 5.6, con el mapeo de prueba que tiene las entradas
// literales (horno-1). Se compara el evento en JSON, letra por letra, y el
// Nats-Msg-Id que A9 deriva de él.
func TestEjemplosDeA5(t *testing.T) {
	m := cargar(t, "testdata/ejemplo-a5")
	casos := []struct {
		nombre string
		l      lectura.Lectura
		evento string
		id     string
	}{
		{
			"Modbus",
			lectura.Lectura{Fuente: "modbus-01", Origen: "holding:0", Valor: 235, Timestamp: 1794830400000000000},
			`{"fuente":"modbus-01","activo":"horno-1","variable":"temperatura","unidad":"°C","valor":23.5,"timestamp":1794830400000000000}`,
			"modbus-01:horno-1:temperatura:1794830400000000000",
		},
		{
			"MQTT",
			lectura.Lectura{Fuente: "mqtt-01", Origen: "planta/linea1/compresor-2:presion_bar", Valor: 1.25, Timestamp: 1794830400250000000},
			`{"fuente":"mqtt-01","activo":"compresor-2","variable":"presion","unidad":"kPa","valor":125,"timestamp":1794830400250000000}`,
			"mqtt-01:compresor-2:presion:1794830400250000000",
		},
		{
			"MQTT en_marcha, mismo payload",
			lectura.Lectura{Fuente: "mqtt-01", Origen: "planta/linea1/compresor-2:en_marcha", Valor: 1, Timestamp: 1794830400250000000},
			`{"fuente":"mqtt-01","activo":"compresor-2","variable":"en_marcha","unidad":"1","valor":1,"timestamp":1794830400250000000}`,
			"mqtt-01:compresor-2:en_marcha:1794830400250000000",
		},
	}
	for _, c := range casos {
		t.Run(c.nombre, func(t *testing.T) {
			ev, err := m.transformar(c.l)
			if err != nil {
				t.Fatal(err)
			}
			datos, err := json.Marshal(ev)
			if err != nil {
				t.Fatal(err)
			}
			if string(datos) != c.evento {
				t.Errorf("evento\n got %s\nwant %s", datos, c.evento)
			}
			if ev.ID() != c.id {
				t.Errorf("ID = %q, se esperaba %q", ev.ID(), c.id)
			}
		})
	}
}

// El mapeo desplegado lleva el mismo registro a equipo-1, no a horno-1.
func TestMapeoDesplegadoUsaEquipo1(t *testing.T) {
	m := cargar(t, dirMapeosDesplegados)
	ev, err := m.transformar(lectura.Lectura{Fuente: "modbus-01", Origen: "holding:0", Valor: 235, Timestamp: 1794830400000000000})
	if err != nil {
		t.Fatal(err)
	}
	if ev.Activo != "equipo-1" || ev.Variable != "temperatura" || ev.Unidad != "°C" || ev.Valor != 23.5 {
		t.Fatalf("evento inesperado: %+v", ev)
	}
	if got, want := ev.ID(), "modbus-01:equipo-1:temperatura:1794830400000000000"; got != want {
		t.Fatalf("ID = %q, se esperaba %q", got, want)
	}
}

// Lo que no se puede transformar es un rechazo definitivo.
func TestLecturasNoTransformables(t *testing.T) {
	m := cargar(t, dirMapeosDesplegados)
	casos := map[string]lectura.Lectura{
		"fuente sin mapeo":         {Fuente: "opcua-01", Origen: "holding:0", Valor: 1, Timestamp: 1},
		"origen sin entrada":       {Fuente: "mqtt-01", Origen: "planta/linea1/compresor-1:vibracion", Valor: 1, Timestamp: 1},
		"resultado no finito":      {Fuente: "modbus-01", Origen: "holding:2", Valor: math.MaxFloat64, Timestamp: 1},
		"timestamp bajo el rango":  {Fuente: "modbus-01", Origen: "holding:0", Valor: 1, Timestamp: math.MinInt64 + 1},
		"timestamp sobre el rango": {Fuente: "modbus-01", Origen: "holding:0", Valor: 1, Timestamp: math.MaxInt64},
	}
	for nombre, l := range casos {
		t.Run(nombre, func(t *testing.T) {
			if ev, err := m.transformar(l); err == nil {
				t.Fatalf("se esperaba un rechazo, salió %+v", ev)
			}
		})
	}
}

// Los extremos que InfluxDB sí admite pasan.
func TestTimestampsEnLosExtremosDelRango(t *testing.T) {
	m := cargar(t, dirMapeosDesplegados)
	for _, ts := range []int64{math.MinInt64 + 2, math.MaxInt64 - 1} {
		if _, err := m.transformar(lectura.Lectura{Fuente: "modbus-01", Origen: "holding:0", Valor: 1, Timestamp: ts}); err != nil {
			t.Errorf("timestamp %d: %v", ts, err)
		}
	}
}
