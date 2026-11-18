package main

import (
	"fmt"
	"math"
	"time"
)

// La fuente mqtt-01 representa una línea con diez compresores simulados, cada
// uno con tres variables. Cada compresor publica en su propio topic, con la
// forma del ejemplo de A5, 5.6: planta/linea1/compresor-1 a compresor-10.
const compresores = 10

// Forma de las señales: funciones simples del tiempo, sin azar, para que las
// pruebas comparen contra valores conocidos.
const (
	periodoOnda         = 300 * time.Second
	amplitudPresion     = 0.2 // bar alrededor de la base
	amplitudTemperatura = 3.0 // grados alrededor de la base
	umbralParada        = -0.9
)

// zonaArgentina es la hora local de la planta simulada. El timestamp sale con
// la diferencia con UTC explícita, como exige RFC 3339, y el adaptador tiene
// que convertirlo a UTC (A5, 5.3).
var zonaArgentina = time.FixedZone("-03:00", -3*60*60)

// formatoTimestamp es RFC 3339 con milisegundos. La precisión real del dato es
// la del origen (A5, 5.3): los nanosegundos restantes quedan en cero.
const formatoTimestamp = "2006-01-02T15:04:05.000Z07:00"

// mensaje es el payload JSON que publica cada compresor. Los nombres y las
// unidades en los nombres de campo (bar, °C) son propios del equipo: el MDC se
// aplica después, en el núcleo (A4, 4.4).
type mensaje struct {
	Ts           string  `json:"ts"`
	PresionBar   float64 `json:"presion_bar"`
	TemperaturaC float64 `json:"temperatura_c"`
	EnMarcha     bool    `json:"en_marcha"`
}

// topic devuelve el topic del compresor n, de 1 a 10.
func topic(n int) string {
	return fmt.Sprintf("planta/linea1/compresor-%d", n)
}

// mensajeDe calcula el payload del compresor n en el instante t, medido desde
// el arranque del simulador.
func mensajeDe(n int, t, inicio time.Time) mensaje {
	segundos := t.Sub(inicio).Seconds()
	onda := math.Sin(2 * math.Pi * segundos / periodoOnda.Seconds())
	k := float64(n - 1)
	return mensaje{
		Ts:           t.In(zonaArgentina).Format(formatoTimestamp),
		PresionBar:   redondear(1.0+0.1*k+amplitudPresion*onda, 3),
		TemperaturaC: redondear(40+2*k+amplitudTemperatura*onda, 2),
		// Cerca del mínimo de la onda el compresor se detiene, así el
		// booleano toma los dos valores durante una corrida.
		EnMarcha: onda > umbralParada,
	}
}

// redondear deja d decimales, para que el payload no lleve ruido de float64.
func redondear(x float64, d int) float64 {
	p := math.Pow(10, float64(d))
	return math.Round(x*p) / p
}
