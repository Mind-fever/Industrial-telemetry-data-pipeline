package main

import (
	"math"
	"math/big"
	"sort"
	"sync"
	"time"
)

// latencias junta la latencia de ingesta de cada evento confirmado, por
// fuente, y la resume cada período (A4, 4.8; A6, 6.5). La latencia de un
// evento es el instante en que se observó el 204 de InfluxDB menos el
// timestamp del evento. Incluye la espera del lote, la escritura y, durante un
// corte, el tiempo en la cola. Si un evento se reentrega después de una
// escritura confirmada, aporta dos observaciones.
type latencias struct {
	mu        sync.Mutex
	porFuente map[string]*periodo
}

// periodo son las observaciones de una fuente desde el último resumen.
type periodo struct {
	obs       []time.Duration
	excluidas int
}

func nuevasLatencias() *latencias {
	return &latencias{porFuente: map[string]*periodo{}}
}

// registrar guarda la observación de un evento confirmado: fin es el instante
// del 204 y ts el timestamp del evento, los dos en nanosegundos Unix. El MDC
// admite timestamps desde el mínimo de InfluxDB (año 1677), y la distancia
// hasta hoy no entra en un time.Duration. Esa observación se cuenta como
// excluida y no entra en el resumen; el evento se escribe y se confirma igual.
func (l *latencias) registrar(fuente string, fin, ts int64) {
	l.mu.Lock()
	defer l.mu.Unlock()
	p := l.porFuente[fuente]
	if p == nil {
		p = &periodo{}
		l.porFuente[fuente] = p
	}
	// fin - ts desborda un int64 solo si ts es negativo y la resta pasa del
	// máximo (fin es positivo: es la hora actual).
	if ts < 0 && fin > math.MaxInt64+ts {
		p.excluidas++
		return
	}
	p.obs = append(p.obs, time.Duration(fin-ts))
}

// resumenLatencia es lo que se informa por fuente en cada período.
type resumenLatencia struct {
	Eventos   int
	Excluidas int // observaciones fuera del rango de time.Duration
	Media     time.Duration
	P50, P95  time.Duration
	Maximo    time.Duration
}

// resumir devuelve el resumen del período por fuente y empieza uno nuevo. Los
// percentiles son de este período: los de períodos distintos no se pueden
// combinar exactamente.
func (l *latencias) resumir() map[string]resumenLatencia {
	l.mu.Lock()
	periodos := l.porFuente
	l.porFuente = map[string]*periodo{}
	l.mu.Unlock()

	resumen := map[string]resumenLatencia{}
	for fuente, p := range periodos {
		r := resumenLatencia{Eventos: len(p.obs), Excluidas: p.excluidas}
		if len(p.obs) > 0 {
			sort.Slice(p.obs, func(i, j int) bool { return p.obs[i] < p.obs[j] })
			r.Media = media(p.obs)
			r.P50 = percentil(p.obs, 0.50)
			r.P95 = percentil(p.obs, 0.95)
			r.Maximo = p.obs[len(p.obs)-1]
		}
		resumen[fuente] = r
	}
	return resumen
}

// media suma con enteros de precisión arbitraria: la suma de muchas latencias
// puede pasar del máximo de un int64, y un float64 redondea las duraciones
// grandes (math.MaxInt64 - 1 ns pasaría a 2^63, que ya no entra). La división
// trunca hacia cero, y el resultado siempre cabe, porque está entre el mínimo
// y el máximo de las observaciones.
func media(obs []time.Duration) time.Duration {
	suma := new(big.Int)
	for _, d := range obs {
		suma.Add(suma, big.NewInt(int64(d)))
	}
	suma.Quo(suma, big.NewInt(int64(len(obs))))
	return time.Duration(suma.Int64())
}

// percentil usa el método del rango más cercano sobre observaciones ya
// ordenadas: el menor valor que deja por debajo o igual al menos la fracción
// p de las observaciones.
func percentil(ordenadas []time.Duration, p float64) time.Duration {
	i := int(math.Ceil(p*float64(len(ordenadas)))) - 1
	if i < 0 {
		i = 0
	}
	return ordenadas[i]
}
