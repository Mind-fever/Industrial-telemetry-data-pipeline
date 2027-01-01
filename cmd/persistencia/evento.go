package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math"

	"github.com/Mind-fever/Industrial-telemetry-data-pipeline/internal/evento"
)

// Rango de timestamps que acepta InfluxDB 1.13.2 (models/time.go:
// MinNanoTime y MaxNanoTime). El núcleo ya rechaza lo que cae afuera; se
// vuelve a mirar acá porque un evento fuera de rango nunca se podría escribir.
const (
	tsMinimo = math.MinInt64 + 2
	tsMaximo = math.MaxInt64 - 1
)

// eventoRecibido usa punteros para distinguir un campo ausente de un cero: un
// evento sin valor no cumple el MDC, uno con valor 0 sí.
type eventoRecibido struct {
	Fuente    *string  `json:"fuente"`
	Activo    *string  `json:"activo"`
	Variable  *string  `json:"variable"`
	Unidad    *string  `json:"unidad"`
	Valor     *float64 `json:"valor"`
	Timestamp *int64   `json:"timestamp"`
}

// decodificar lee un evento del stream y comprueba que cumpla el MDC (A5, 5.3)
// antes de llamar a InfluxDB. Un error acá es definitivo: el mismo mensaje
// fallaría igual en cada entrega, así que se le da Term.
func decodificar(datos []byte) (evento.Evento, error) {
	var r eventoRecibido
	dec := json.NewDecoder(bytes.NewReader(datos))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&r); err != nil {
		return evento.Evento{}, fmt.Errorf("evento ilegible: %v", err)
	}
	if err := dec.Decode(&struct{}{}); !errors.Is(err, io.EOF) {
		return evento.Evento{}, errors.New("evento ilegible: hay datos después del objeto")
	}

	var faltan []string
	for _, c := range []struct {
		nombre  string
		ausente bool
	}{
		{"fuente", r.Fuente == nil},
		{"activo", r.Activo == nil},
		{"variable", r.Variable == nil},
		{"unidad", r.Unidad == nil},
		{"valor", r.Valor == nil},
		{"timestamp", r.Timestamp == nil},
	} {
		if c.ausente {
			faltan = append(faltan, c.nombre)
		}
	}
	if len(faltan) > 0 {
		return evento.Evento{}, fmt.Errorf("faltan campos del MDC: %v", faltan)
	}

	e := evento.Evento{
		Fuente: *r.Fuente, Activo: *r.Activo, Variable: *r.Variable,
		Unidad: *r.Unidad, Valor: *r.Valor, Timestamp: *r.Timestamp,
	}
	for _, n := range []struct{ campo, valor string }{
		{"fuente", e.Fuente}, {"activo", e.Activo}, {"variable", e.Variable},
	} {
		if !evento.NombreValido(n.valor) {
			return e, fmt.Errorf("%s %q no respeta el alfabeto de los nombres", n.campo, n.valor)
		}
	}
	if err := evento.ValidarUnidad(e.Unidad); err != nil {
		return e, err
	}
	// encoding/json no produce NaN ni infinitos, pero la comprobación deja
	// explícito que InfluxDB no los admite.
	if math.IsNaN(e.Valor) || math.IsInf(e.Valor, 0) {
		return e, fmt.Errorf("valor no finito: %v", e.Valor)
	}
	if e.Timestamp < tsMinimo || e.Timestamp > tsMaximo {
		return e, fmt.Errorf("timestamp %d fuera del rango de InfluxDB", e.Timestamp)
	}
	return e, nil
}

// pendienteDeEvento es la conversión del procesador de telemetría: lee el
// evento, comprueba el MDC y arma su punto.
func pendienteDeEvento(datos []byte) (pendiente, error) {
	e, err := decodificar(datos)
	if err != nil {
		return pendiente{}, err
	}
	return pendiente{linea: linea(e), id: e.ID(), fuente: e.Fuente, timestamp: e.Timestamp, ev: &e}, nil
}
