// Package envio entrega las lecturas de un adaptador al núcleo por HTTP, con un
// buffer acotado en memoria para cuando el núcleo no responde (A4, 4.4).
//
// Contrato con el núcleo (decisión de A8): POST de una lectura en JSON a la ruta
// lectura.Ruta.
//
//   - 204: lectura aceptada.
//   - 422: rechazo definitivo (lectura no transformable). Se cuenta como
//     rechazada y no se reenvía.
//   - Cualquier otra respuesta (redirecciones incluidas, que no se siguen), un
//     error de red o un tiempo agotado: fallo recuperable. La lectura queda
//     primera en la cola y se reintenta. Un 4xx distinto de 422 se registra
//     además como error de configuración, porque indica una ruta o un formato
//     mal puestos, no un núcleo ocupado. Un 404 no puede vaciar el buffer:
//     no dice nada de la lectura.
//
// Las lecturas salen en el orden en que llegaron. Si el buffer está lleno, la
// lectura nueva se descarta y se cuenta: nunca se pierde una sin contarla.
package envio

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"net/http"
	"sync"
	"sync/atomic"
	"time"

	"github.com/Mind-fever/Industrial-telemetry-data-pipeline/internal/lectura"
)

// Contadores son acumulativos desde el arranque del adaptador (A4, 4.8).
type Contadores struct {
	Enviadas    atomic.Uint64 // aceptadas por el núcleo (204)
	Rechazadas  atomic.Uint64 // rechazo definitivo; el adaptador también suma acá lo que no pudo decodificar
	Descartadas atomic.Uint64 // no entraron porque el buffer estaba lleno
}

// estado del núcleo visto desde el adaptador, para registrar en el log solo
// los cambios y no una línea por reintento.
type estado int

const (
	disponible estado = iota
	noDisponible
	errorDeConfiguracion
)

// resultado de un intento de envío.
type resultado int

const (
	aceptada resultado = iota
	rechazada
	reintentar
)

// Enviador mantiene la cola de lecturas pendientes y las envía de a una.
type Enviador struct {
	url       string
	cliente   *http.Client
	capacidad int
	reintento time.Duration
	c         *Contadores

	mu    sync.Mutex
	cola  []lectura.Lectura
	aviso chan struct{} // despierta al bucle de envío cuando llega una lectura

	estado estado // solo lo usa el bucle de envío
}

// Nuevo crea un enviador hacia baseURL (por ejemplo http://nucleo:8080). La
// capacidad es la cantidad máxima de lecturas pendientes, timeout el tiempo
// máximo de cada petición y reintento la espera entre intentos fallidos.
func Nuevo(baseURL string, capacidad int, timeout, reintento time.Duration, c *Contadores) *Enviador {
	return &Enviador{
		url: baseURL + lectura.Ruta,
		cliente: &http.Client{
			Timeout: timeout,
			// No se siguen redirecciones: el contrato tiene una sola ruta, y
			// una redirección es "otra respuesta", que se reintenta.
			CheckRedirect: func(*http.Request, []*http.Request) error {
				return http.ErrUseLastResponse
			},
		},
		capacidad: capacidad,
		reintento: reintento,
		c:         c,
		aviso:     make(chan struct{}, 1),
	}
}

// Encolar agrega una lectura al final de la cola. Si la cola está llena, la
// descarta y la cuenta.
func (e *Enviador) Encolar(l lectura.Lectura) {
	e.mu.Lock()
	if len(e.cola) >= e.capacidad {
		e.mu.Unlock()
		e.c.Descartadas.Add(1)
		return
	}
	e.cola = append(e.cola, l)
	e.mu.Unlock()

	// Aviso sin bloquear: si ya hay uno pendiente, el bucle se va a despertar
	// igual y va a encontrar la cola con todo lo nuevo.
	select {
	case e.aviso <- struct{}{}:
	default:
	}
}

// Pendientes devuelve cuántas lecturas esperan ser enviadas.
func (e *Enviador) Pendientes() int {
	e.mu.Lock()
	defer e.mu.Unlock()
	return len(e.cola)
}

// Ejecutar envía las lecturas pendientes hasta que se cancele ctx. Ante un
// fallo recuperable espera el tiempo de reintento y vuelve a probar con la
// misma lectura, para no alterar el orden.
func (e *Enviador) Ejecutar(ctx context.Context) {
	for {
		if e.Pendientes() == 0 {
			select {
			case <-e.aviso:
				continue
			case <-ctx.Done():
				return
			}
		}
		if e.intentar(ctx) == reintentar {
			select {
			case <-time.After(e.reintento):
			case <-ctx.Done():
				return
			}
		}
	}
}

// intentar envía la primera lectura de la cola una vez. Si fue aceptada o
// rechazada, la saca de la cola; si hay que reintentar, la deja primera.
func (e *Enviador) intentar(ctx context.Context) resultado {
	e.mu.Lock()
	if len(e.cola) == 0 {
		e.mu.Unlock()
		return aceptada
	}
	l := e.cola[0]
	e.mu.Unlock()

	r := e.enviar(ctx, l)
	switch r {
	case aceptada:
		e.c.Enviadas.Add(1)
		e.sacarPrimera()
	case rechazada:
		e.c.Rechazadas.Add(1)
		e.sacarPrimera()
	}
	return r
}

// sacarPrimera quita la primera lectura de la cola. Encolar solo agrega al
// final, así que la primera sigue siendo la que se acaba de enviar.
func (e *Enviador) sacarPrimera() {
	e.mu.Lock()
	e.cola[0] = lectura.Lectura{}
	e.cola = e.cola[1:]
	e.mu.Unlock()
}

// enviar hace la petición HTTP y clasifica la respuesta según el contrato.
func (e *Enviador) enviar(ctx context.Context, l lectura.Lectura) resultado {
	cuerpo, err := json.Marshal(l)
	if err != nil {
		// Un valor no finito (NaN o infinito) no se puede escribir en JSON:
		// es una lectura que nunca va a poder entregarse.
		log.Printf("lectura %s %s no se puede codificar: %v", l.Fuente, l.Origen, err)
		return rechazada
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, e.url, bytes.NewReader(cuerpo))
	if err != nil {
		e.marcarFallo(fmt.Errorf("petición mal formada: %w", err))
		return reintentar
	}
	req.Header.Set("Content-Type", "application/json")

	resp, err := e.cliente.Do(req)
	if err != nil {
		e.marcarFallo(err)
		return reintentar
	}
	// Se lee el cuerpo entero para que el cliente pueda reusar la conexión.
	io.Copy(io.Discard, resp.Body)
	resp.Body.Close()

	switch {
	case resp.StatusCode == http.StatusNoContent:
		e.marcarDisponible()
		return aceptada
	case resp.StatusCode == http.StatusUnprocessableEntity:
		e.marcarDisponible()
		return rechazada
	case resp.StatusCode >= 400 && resp.StatusCode < 500:
		e.marcarErrorDeConfiguracion(resp.Status)
		return reintentar
	default:
		e.marcarFallo(fmt.Errorf("el núcleo respondió %s", resp.Status))
		return reintentar
	}
}

// marcarFallo, marcarErrorDeConfiguracion y marcarDisponible registran en el
// log solo los cambios de estado, para no escribir una línea por segundo
// mientras dura el problema.
func (e *Enviador) marcarFallo(err error) {
	if e.estado != noDisponible {
		log.Printf("núcleo no disponible, las lecturas quedan en el buffer: %v", err)
		e.estado = noDisponible
	}
}

func (e *Enviador) marcarErrorDeConfiguracion(status string) {
	if e.estado != errorDeConfiguracion {
		log.Printf("error de configuración: el núcleo respondió %s a POST %s; las lecturas quedan en el buffer", status, e.url)
		e.estado = errorDeConfiguracion
	}
}

func (e *Enviador) marcarDisponible() {
	if e.estado != disponible {
		log.Print("núcleo disponible otra vez")
		e.estado = disponible
	}
}
