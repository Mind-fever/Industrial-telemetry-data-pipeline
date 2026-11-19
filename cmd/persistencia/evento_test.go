package main

import (
	"math"
	"strings"
	"testing"
	"time"

	"github.com/Mind-fever/Industrial-telemetry-data-pipeline/internal/evento"
)

// El ejemplo MQTT de A5, 5.6 llega al punto con el timestamp entero exacto y
// el valor como número de punto flotante.
func TestLineaDelEjemploMQTTDeA5(t *testing.T) {
	e, err := decodificar([]byte(`{"fuente":"mqtt-01","activo":"compresor-2","variable":"presion","unidad":"kPa","valor":125,"timestamp":1794830400250000000}`))
	if err != nil {
		t.Fatal(err)
	}
	want := "telemetria,activo=compresor-2,fuente=mqtt-01,unidad=kPa,variable=presion valor=125 1794830400250000000"
	if got := linea(e); got != want {
		t.Fatalf("linea:\n%s\nse esperaba:\n%s", got, want)
	}
}

// La unidad en UTF-8 pasa sin cambios, y un valor con decimales también.
func TestLineaDelEjemploModbusDeA5(t *testing.T) {
	e := evento.Evento{Fuente: "modbus-01", Activo: "horno-1", Variable: "temperatura", Unidad: "°C", Valor: 23.5, Timestamp: 1794830400000000000}
	want := "telemetria,activo=horno-1,fuente=modbus-01,unidad=°C,variable=temperatura valor=23.5 1794830400000000000"
	if got := linea(e); got != want {
		t.Fatalf("linea:\n%s\nse esperaba:\n%s", got, want)
	}
}

// Lo que no cumple el MDC se detecta antes de llamar a InfluxDB.
func TestEventosQueNoCumplenElMDC(t *testing.T) {
	casos := map[string]struct{ json, motivo string }{
		"no es JSON":           {`hola`, "ilegible"},
		"campo desconocido":    {`{"fuente":"f","activo":"a","variable":"v","unidad":"1","valor":1,"timestamp":1,"extra":1}`, "ilegible"},
		"timestamp con coma":   {`{"fuente":"f","activo":"a","variable":"v","unidad":"1","valor":1,"timestamp":1.5}`, "ilegible"},
		"dos objetos":          {`{"fuente":"f","activo":"a","variable":"v","unidad":"1","valor":1,"timestamp":1}{}`, "después del objeto"},
		"sin fuente":           {`{"activo":"a","variable":"v","unidad":"1","valor":1,"timestamp":1}`, "fuente"},
		"nombre con mayúscula": {`{"fuente":"F","activo":"a","variable":"v","unidad":"1","valor":1,"timestamp":1}`, "alfabeto"},
		"unidad con espacio":   {`{"fuente":"f","activo":"a","variable":"v","unidad":"N m","valor":1,"timestamp":1}`, "unidad"},
		"timestamp mínimo":     {`{"fuente":"f","activo":"a","variable":"v","unidad":"1","valor":1,"timestamp":-9223372036854775808}`, "rango"},
	}
	for nombre, c := range casos {
		t.Run(nombre, func(t *testing.T) {
			_, err := decodificar([]byte(c.json))
			if err == nil || !strings.Contains(err.Error(), c.motivo) {
				t.Fatalf("error %v, se esperaba uno con %q", err, c.motivo)
			}
		})
	}
}

// Los percentiles se calculan sobre las observaciones del período, y el
// período siguiente empieza vacío.
func TestResumenDeLatencia(t *testing.T) {
	l := nuevasLatencias()
	fin := int64(1794830400000000000)
	for i := 1; i <= 20; i++ {
		l.registrar("modbus-01", fin, fin-int64(time.Duration(i)*time.Millisecond))
	}
	r := l.resumir()["modbus-01"]
	if r.Eventos != 20 || r.P50 != 10*time.Millisecond || r.P95 != 19*time.Millisecond ||
		r.Maximo != 20*time.Millisecond || r.Media != 10500*time.Microsecond {
		t.Fatalf("resumen %+v", r)
	}
	if len(l.resumir()) != 0 {
		t.Fatal("el período siguiente tenía que empezar vacío")
	}
}

// Una duración que cabe en time.Duration pero no en float64 sin redondeo: la
// media de una sola observación es exactamente esa observación.
func TestMediaSinPasarPorFloat64(t *testing.T) {
	l := nuevasLatencias()
	l.registrar("modbus-01", math.MaxInt64-1, 0)
	if r := l.resumir()["modbus-01"]; r.Media != time.Duration(math.MaxInt64-1) || r.Excluidas != 0 {
		t.Fatalf("resumen %+v", r)
	}
}
