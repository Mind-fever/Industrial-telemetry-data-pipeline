package main

import (
	"slices"
	"sync"
	"time"
)

// atrasoMaximo es el de la spec: más que eso, el escalón falla o no vale.
const atrasoMaximo = time.Second

// segundo resume lo que pasó en un segundo de la corrida.
type segundo struct {
	Segundo      int     `json:"segundo"`
	Envios       int     `json:"envios"`
	AtrasoMaxMs  float64 `json:"atraso_max_ms"`
	OcupadosMax  int     `json:"ocupados_max"`
	RespuestaP50 float64 `json:"respuesta_p50_ms"`
	RespuestaP95 float64 `json:"respuesta_p95_ms"`
	RespuestaMax float64 `json:"respuesta_max_ms"`

	respuestas []float64
}

type detalleReintento struct {
	Reintento string  `json:"reintento"` // motivo
	EnS       float64 `json:"en_s"`
}

// registro junta lo que hace falta para decir quién limitó la corrida.
type registro struct {
	mu         sync.Mutex
	inicio     time.Time
	enParalelo int // lugares del generador
	segundos   []segundo
	motivos    map[string]int
	detalle    []detalleReintento
	reintentos int
	rechazadas int
}

func nuevoRegistro(inicio time.Time, enParalelo int) *registro {
	return &registro{inicio: inicio, enParalelo: enParalelo, motivos: map[string]int{}}
}

// en devuelve el segundo de t y crea los que falten. Con el mutex tomado.
func (r *registro) en(t time.Time) *segundo {
	n := max(0, int(t.Sub(r.inicio)/time.Second))
	for len(r.segundos) <= n {
		r.segundos = append(r.segundos, segundo{Segundo: len(r.segundos)})
	}
	return &r.segundos[n]
}

func (r *registro) envio(t time.Time, atraso time.Duration, ocupados int) {
	r.mu.Lock()
	defer r.mu.Unlock()
	s := r.en(t)
	s.Envios++
	s.AtrasoMaxMs = max(s.AtrasoMaxMs, enMs(atraso))
	s.OcupadosMax = max(s.OcupadosMax, ocupados)
}

// respuesta se anota en el segundo en que empezó la petición.
func (r *registro) respuesta(t time.Time, tardo time.Duration) {
	r.mu.Lock()
	defer r.mu.Unlock()
	s := r.en(t)
	s.respuestas = append(s.respuestas, enMs(tardo))
}

func (r *registro) reintento(t time.Time, motivo string) {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.reintentos++
	r.motivos[motivo]++
	if len(r.detalle) < maxDetalle {
		r.detalle = append(r.detalle, detalleReintento{motivo, t.Sub(r.inicio).Seconds()})
	}
}

func (r *registro) rechazo() {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.rechazadas++
}

// causaDelAtraso aplica la regla del plan: en el primer segundo con más de 1 s
// de atraso se miran ese y el anterior. Si los lugares llegaron a llenarse, el
// que no respondió a tiempo fue el sistema; si no, el límite es del generador.
// Sin un atraso así, devuelve "".
func causaDelAtraso(ss []segundo, enParalelo int) string {
	for i, s := range ss {
		if s.AtrasoMaxMs <= enMs(atrasoMaximo) {
			continue
		}
		if s.OcupadosMax >= enParalelo || i > 0 && ss[i-1].OcupadosMax >= enParalelo {
			return "sistema"
		}
		return "generador"
	}
	return ""
}

// volcarSegundos escribe lo de cada segundo y cada reintento. Con el mutex tomado.
func (r *registro) volcarSegundos(escribir func(any)) (atraso float64) {
	for i := range r.segundos {
		s := &r.segundos[i]
		atraso = max(atraso, s.AtrasoMaxMs)
		if n := len(s.respuestas); n > 0 {
			slices.Sort(s.respuestas)
			s.RespuestaP50, s.RespuestaP95, s.RespuestaMax = s.respuestas[(n-1)/2], s.respuestas[(n*95+99)/100-1], s.respuestas[n-1]
		}
		escribir(s)
	}
	for _, d := range r.detalle {
		escribir(d)
	}
	return atraso
}

// cortar escribe lo que haya, sin resumen: el generador no llegó a terminar. No
// suelta el mutex, porque después de esto el proceso termina.
func (r *registro) cortar(escribir func(any)) {
	r.mu.Lock()
	r.volcarSegundos(escribir)
}

func (r *registro) volcar(escribir func(any), enviados, previstos int, finEnvio time.Duration) {
	r.mu.Lock()
	defer r.mu.Unlock()
	atraso := r.volcarSegundos(escribir)
	escribir(map[string]any{
		"enviados": enviados, "previstos": previstos, "rechazadas": r.rechazadas,
		"reintentos": r.reintentos, "motivos": r.motivos,
		"atraso_max_ms": atraso, "causa_del_atraso": causaDelAtraso(r.segundos, r.enParalelo), "fin_envio_s": finEnvio.Seconds(),
	})
}

func enMs(d time.Duration) float64 { return float64(d) / float64(time.Millisecond) }
