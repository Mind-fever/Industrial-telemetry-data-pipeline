package main

import (
	"fmt"
	"math"

	"github.com/Mind-fever/Industrial-telemetry-data-pipeline/internal/evento"
	"github.com/Mind-fever/Industrial-telemetry-data-pipeline/internal/lectura"
)

// Rango de timestamps que InfluxDB 1.x admite: de 1677-09-21 a 2262-04-11 UTC
// (A5, Notas para la Fase III). Son los extremos de InfluxDB 1.13.2,
// models/time.go: los dos enteros más bajos los reserva como centinelas y el
// más alto lo usa como límite exclusivo.
const (
	tsMinimoInflux = math.MinInt64 + 2
	tsMaximoInflux = math.MaxInt64 - 1
)

// transformar convierte una lectura en el evento canónico con el mapeo de su
// fuente (A5, 5.3 y 5.4). Un error es siempre un rechazo definitivo: la misma
// lectura va a fallar igual cada vez, así que no tiene sentido reintentarla.
func (m mapeos) transformar(l lectura.Lectura) (evento.Evento, error) {
	entradas, ok := m[l.Fuente]
	if !ok {
		return evento.Evento{}, fmt.Errorf("la fuente %q no tiene mapeo", l.Fuente)
	}
	e, ok := entradas[l.Origen]
	if !ok {
		return evento.Evento{}, fmt.Errorf("el origen %q no tiene entrada en el mapeo de %s", l.Origen, l.Fuente)
	}
	if l.Timestamp < tsMinimoInflux || l.Timestamp > tsMaximoInflux {
		return evento.Evento{}, fmt.Errorf("el timestamp %d está fuera del rango de InfluxDB", l.Timestamp)
	}
	valor := l.Valor*e.Factor + e.Desplazamiento
	// InfluxDB no admite NaN ni infinitos, y un valor finito multiplicado por
	// un factor grande puede desbordar.
	if math.IsNaN(valor) || math.IsInf(valor, 0) {
		return evento.Evento{}, fmt.Errorf("el valor %v con factor %v y desplazamiento %v no da un número finito",
			l.Valor, e.Factor, e.Desplazamiento)
	}
	return evento.Evento{
		Fuente:    l.Fuente,
		Activo:    e.Activo,
		Variable:  e.Variable,
		Unidad:    e.Unidad,
		Valor:     valor,
		Timestamp: l.Timestamp, // sin cambios: se fija una sola vez (A4, 4.4)
	}, nil
}
