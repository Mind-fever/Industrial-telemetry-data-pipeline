package main

import (
	"log"
	"sync/atomic"
	"time"

	"github.com/nats-io/nats.go/jetstream"

	"github.com/Mind-fever/Industrial-telemetry-data-pipeline/internal/evento"
	"github.com/Mind-fever/Industrial-telemetry-data-pipeline/internal/metricas"
)

// escritor guarda un lote entero en la base. Devuelve nil solo si la base
// confirmó todos los mensajes: es lo único que habilita el ack. Hay dos:
// InfluxDB (influx.go) y TimescaleDB (timescale.go).
type escritor interface {
	escribir(ps []pendiente) error
	// confirmacion dice, para el log, qué respuesta de la base se tomó como confirmación.
	confirmacion() string
}

// contadores son acumulativos desde el arranque (A4, 4.8). Hay un juego por
// stream consumido; van al log y al stream de métricas en cada toma.
type contadores struct {
	recibidos          atomic.Uint64 // entregas de JetStream, reentregas incluidas
	reentregas         atomic.Uint64 // entregas con número de entrega mayor que 1
	escritos           atomic.Uint64 // eventos con ack enviado después de un 204
	escrituras204      atomic.Uint64 // peticiones a InfluxDB respondidas con 204
	escriturasFallidas atomic.Uint64 // peticiones con fallo común: red, timeout, redirección o 5xx
	// rechazosInflux cuenta las peticiones respondidas con un 400 de escritura
	// parcial (lote o evento aislado) y rechazosGenericos las respondidas con
	// cualquier otro 400. Van separados para distinguirlos en A12.
	rechazosInflux      atomic.Uint64
	rechazosGenericos   atomic.Uint64
	terminados          atomic.Uint64 // eventos que no cumplen el MDC, con Term enviado
	erroresConfirmacion atomic.Uint64 // errores al enviar Ack, Nak o Term
}

// enteros devuelve los contadores con los nombres del log, para la muestra.
func (c *contadores) enteros() map[string]int64 {
	return map[string]int64{
		"recibidos":            metricas.Entero(c.recibidos.Load()),
		"reentregas":           metricas.Entero(c.reentregas.Load()),
		"escritos":             metricas.Entero(c.escritos.Load()),
		"escrituras_204":       metricas.Entero(c.escrituras204.Load()),
		"escrituras_fallidas":  metricas.Entero(c.escriturasFallidas.Load()),
		"rechazos_influx":      metricas.Entero(c.rechazosInflux.Load()),
		"rechazos_genericos":   metricas.Entero(c.rechazosGenericos.Load()),
		"terminados":           metricas.Entero(c.terminados.Load()),
		"errores_confirmacion": metricas.Entero(c.erroresConfirmacion.Load()),
	}
}

// pendiente es un mensaje válido que todavía no se confirmó: un evento de
// telemetría o una muestra de métricas, ya convertido en su punto.
type pendiente struct {
	msg   jetstream.Msg
	linea string // el punto en el formato de escritura de InfluxDB
	id    string // identidad para el log
	// ev y muestra son lo mismo que linea, sin formatear: los usa la escritura
	// en TimescaleDB. Se completa uno solo, según el stream.
	ev      *evento.Evento
	muestra *metricas.Muestra
	// fuente y timestamp alimentan la latencia de ingesta; solo los usa el
	// procesador de telemetría.
	fuente    string
	timestamp int64
	// cola y cierre son las marcas intermedias de los tramos (histograma.go).
	cola, cierre int64
}

// estadoEscritura es lo último que se sabe de InfluxDB, para registrar en el
// log solo los cambios y no una línea por lote.
type estadoEscritura int

const (
	sinEscrituras estadoEscritura = iota // recién arrancó
	escribiendo                          // el último resultado fue un 204
	fallando                             // el último resultado fue un fallo común
)

// procesador decide qué hacer con cada mensaje de un lote (A4, 4.6): ack solo
// después del 204 de InfluxDB, Term para lo que no cumple su formato y Nak con
// demora para todo lo demás. No reintenta por su cuenta: la que vuelve a
// entregar es JetStream. Hay uno por stream consumido (telemetría y
// métricas); cambian solo la conversión y la latencia.
type procesador struct {
	nombre string // stream que consume, para el log
	// convertir lee un mensaje y arma su punto; un error es definitivo.
	convertir func(datos []byte) (pendiente, error)
	w         escritor
	c         *contadores
	lat       *latencias // nil en el procesador de métricas
	tramos    *tramos    // nil en el procesador de métricas

	// esperaAck es la espera de confirmación del consumidor y timeout el de
	// cada escritura. Con los dos se calcula si queda tiempo para aislar un
	// lote rechazado antes de que JetStream lo vuelva a entregar.
	esperaAck time.Duration
	timeout   time.Duration
	// demora es la que se le pide a JetStream antes de reentregar un evento
	// no confirmado. El tiempo real de recuperación lo mide A12.
	demora time.Duration

	// estado registra el primer 204 y el primer fallo común desde el
	// arranque o desde el último cambio. Cada 204 queda además en el
	// contador escrituras204.
	estado estadoEscritura
}

// margenAck deja tiempo para mandar los acks antes de que venza la espera de
// confirmación.
const margenAck = 2 * time.Second

// procesar recibe un lote ya entregado. entrega es el instante en que se pidió
// el lote, anterior a la entrega real: medir desde ahí es conservador.
func (p *procesador) procesar(msgs []jetstream.Msg, entrega time.Time) {
	cierre := time.Now().UnixNano() // el lote ya está completo o venció su espera
	var validos []pendiente
	for _, m := range msgs {
		p.c.recibidos.Add(1)
		var cola int64
		if md, err := m.Metadata(); err == nil {
			if md.NumDelivered > 1 {
				p.c.reentregas.Add(1)
			}
			if !md.Timestamp.IsZero() {
				cola = md.Timestamp.UnixNano()
			}
		}
		v, err := p.convertir(m.Data())
		if err != nil {
			p.terminar(m, err)
			continue
		}
		v.msg, v.cola, v.cierre = m, cola, cierre
		validos = append(validos, v)
	}
	if len(validos) == 0 {
		return
	}

	err := p.w.escribir(validos)
	if err == nil {
		p.confirmar(validos)
		return
	}
	switch clasificar(err) {
	case rechazoParcial:
		p.c.rechazosInflux.Add(1)
		if len(validos) == 1 {
			// Un lote de un evento ya está aislado: escribirlo otra vez daría
			// lo mismo.
			p.rechazado(validos[0], err)
			return
		}
		log.Printf("%s: lote de %d mensajes: %v; se aíslan uno por uno", p.nombre, len(validos), err)
		p.aislar(validos, entrega)
	case rechazoGenerico:
		// Causa desconocida o común a la petición: aislar repetiría la falla
		// una vez por evento. Todo el lote queda para reentrega.
		p.c.rechazosGenericos.Add(1)
		log.Printf("%s: lote de %d mensajes: %v; queda entero para reentrega", p.nombre, len(validos), err)
		p.devolver(validos)
	default:
		p.registrarFalloComun(err, len(validos))
		p.devolver(validos)
	}
}

// aislar escribe de a un evento los de un lote que InfluxDB rechazó con una
// escritura parcial. Se confirman los que obtienen 204; los que siguen
// rechazados de forma parcial quedan para reentrega con la causa en el log.
// Ninguno recibe Term: cumplen el MDC, y el rechazo puede deberse a la base
// (por ejemplo, su política de retención). Un evento que InfluxDB rechaza
// siempre queda pendiente hasta que se corrija la causa: se prioriza conservar
// el dato y el problema queda a la vista.
func (p *procesador) aislar(validos []pendiente, entrega time.Time) {
	for i, v := range validos {
		// Si no alcanza el tiempo para otra escritura antes de que venza la
		// espera de confirmación, se devuelve el resto. Eso hace menos
		// probable escribir en paralelo con una reentrega, pero no lo impide:
		// la garantía ante una superposición es la idempotencia del punto,
		// porque la copia cae sobre el mismo punto (A4, 4.6).
		if time.Since(entrega)+p.timeout+margenAck > p.esperaAck {
			log.Printf("%s: sin tiempo para seguir aislando: %d mensajes quedan para reentrega", p.nombre, len(validos)-i)
			p.devolver(validos[i:])
			return
		}
		err := p.w.escribir(validos[i : i+1])
		if err == nil {
			p.confirmar(validos[i : i+1])
			continue
		}
		switch clasificar(err) {
		case rechazoParcial:
			p.c.rechazosInflux.Add(1)
			p.rechazado(v, err)
		case rechazoGenerico:
			// Ya no se sabe si el problema es de este evento: se corta el
			// aislamiento y se conservan este y los que faltan.
			p.c.rechazosGenericos.Add(1)
			log.Printf("%s: %s (secuencia %d): %v; se corta el aislamiento y %d mensajes quedan para reentrega",
				p.nombre, v.id, secuencia(v.msg), err, len(validos)-i)
			p.devolver(validos[i:])
			return
		default:
			// Un fallo común no es de este evento: se corta el aislamiento y
			// se conservan todos los que faltan.
			p.registrarFalloComun(err, len(validos)-i)
			p.devolver(validos[i:])
			return
		}
	}
}

// confirmar se llama solo después de un 204: registra la latencia y manda el
// ack de cada evento. Ack y no DoubleAck: si el ack se pierde, JetStream
// reentrega y la copia cae sobre el mismo punto (A4, 4.6). Un Ack sin error
// acredita que se envió; el retiro del mensaje se observa en JetStream.
func (p *procesador) confirmar(ps []pendiente) {
	p.c.escrituras204.Add(1)
	fin := time.Now().UnixNano()
	if p.estado != escribiendo {
		p.estado = escribiendo
		log.Printf("%s: %s (primera escritura desde el arranque o desde el último fallo): se confirman %d mensajes", p.nombre, p.w.confirmacion(), len(ps))
	}
	for _, v := range ps {
		if p.lat != nil {
			p.lat.registrar(v.fuente, fin, v.timestamp)
		}
		if p.tramos != nil {
			p.tramos.registrar(v.fuente, marcas{lectura: v.timestamp, cola: v.cola, cierre: v.cierre, respuesta: fin})
		}
		if err := v.msg.Ack(); err != nil {
			p.c.erroresConfirmacion.Add(1)
			log.Printf("%s: ack de %s (secuencia %d): %v", p.nombre, v.id, secuencia(v.msg), err)
			continue
		}
		p.c.escritos.Add(1)
	}
}

// rechazado deja para reentrega un evento válido que InfluxDB rechazó solo
// con una escritura parcial, con la causa en el log.
func (p *procesador) rechazado(v pendiente, err error) {
	log.Printf("%s: %s (secuencia %d) rechazado por la base, queda para reentrega: %v",
		p.nombre, v.id, secuencia(v.msg), err)
	p.devolver([]pendiente{v})
}

// devolver deja los eventos sin confirmar y le pide a JetStream que los vuelva
// a entregar después de la demora.
func (p *procesador) devolver(ps []pendiente) {
	for _, v := range ps {
		if err := v.msg.NakWithDelay(p.demora); err != nil {
			p.c.erroresConfirmacion.Add(1)
			log.Printf("%s: nak de %s (secuencia %d): %v", p.nombre, v.id, secuencia(v.msg), err)
		}
	}
}

// terminar descarta un mensaje que no cumple su formato: fallaría igual en cada
// entrega. Term lo saca del stream como un ack (NATS, "Retention policies").
// Se cuenta recién cuando el Term se envió sin error; si falla, el mensaje
// vuelve a entregarse y se intenta de nuevo.
func (p *procesador) terminar(m jetstream.Msg, motivo error) {
	if err := m.TermWithReason(motivo.Error()); err != nil {
		p.c.erroresConfirmacion.Add(1)
		log.Printf("%s: term de la secuencia %d no enviado (%v); motivo del descarte: %v", p.nombre, secuencia(m), err, motivo)
		return
	}
	p.c.terminados.Add(1)
	log.Printf("%s: Term enviado (secuencia %d, subject %s): %v", p.nombre, secuencia(m), m.Subject(), motivo)
}

// registrarFalloComun cuenta un fallo de red, timeout, redirección o 5xx y lo
// registra una vez por corte, incluido un corte que ya existía al arrancar.
func (p *procesador) registrarFalloComun(err error, eventos int) {
	p.c.escriturasFallidas.Add(1)
	if p.estado != fallando {
		p.estado = fallando
		log.Printf("%s: escritura fallida, %d mensajes quedan para reentrega (se registra solo el primer fallo hasta el próximo 204): %v", p.nombre, eventos, err)
	}
}

func lineasDe(ps []pendiente) []string {
	lineas := make([]string, len(ps))
	for i, v := range ps {
		lineas[i] = v.linea
	}
	return lineas
}

// secuencia devuelve la secuencia del mensaje en el stream, para el log; 0 si
// no se puede leer.
func secuencia(m jetstream.Msg) uint64 {
	md, err := m.Metadata()
	if err != nil {
		return 0
	}
	return md.Sequence.Stream
}
