package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net/http"
	"sync/atomic"

	"github.com/Mind-fever/Industrial-telemetry-data-pipeline/internal/lectura"
)

// maxCuerpo es el tamaño máximo de una petición. Una lectura ocupa unos 150 bytes; el límite
// solo evita que un cuerpo enorme ocupe la memoria de un contenedor de 32 MiB.
const maxCuerpo = 64 << 10

// contadores del núcleo, acumulativos desde el arranque (A4, 4.8). Cada
// petición termina en exactamente uno de los cinco últimos.
type contadores struct {
	recibidas         atomic.Uint64 // peticiones a POST /lecturas
	publicadas        atomic.Uint64 // 204: JetStream guardó un evento nuevo
	duplicadas        atomic.Uint64 // 204: JetStream ya tenía ese Nats-Msg-Id
	rechazadas        atomic.Uint64 // 422: lectura no transformable
	rechazosStream    atomic.Uint64 // 503: stream lleno
	fallosPublicacion atomic.Uint64 // 503: cualquier otra causa (la causa va al log)
}

// servidor atiende la interfaz adaptador-núcleo (A4, 4.4).
type servidor struct {
	m   mapeos
	pub publicador
	c   *contadores
}

// recibir es el handler de POST /lecturas. Contrato (A8 y A9):
//
//   - 204 recién cuando JetStream confirmó la publicación, también si la
//     reconoció como duplicada: el adaptador puede retirar la lectura.
//   - 422 si la lectura no se puede transformar: rechazo definitivo, el
//     adaptador no la reenvía.
//   - 503 si la publicación falló: fallo recuperable, el adaptador la conserva
//     y reintenta.
func (s *servidor) recibir(w http.ResponseWriter, r *http.Request) {
	s.c.recibidas.Add(1)

	l, err := decodificar(http.MaxBytesReader(w, r.Body, maxCuerpo))
	if err != nil {
		s.rechazar(w, fmt.Errorf("lectura ilegible: %w", err))
		return
	}
	ev, err := s.m.transformar(l)
	if err != nil {
		s.rechazar(w, err)
		return
	}

	res, err := s.pub.publicar(ev)
	switch res {
	case publicado:
		s.c.publicadas.Add(1)
		w.WriteHeader(http.StatusNoContent)
	case duplicado:
		// El PubAck reconoce una publicación previa con el mismo Nats-Msg-Id;
		// no prueba que el mensaje siga en el stream (pudo ya consumirse).
		s.c.duplicadas.Add(1)
		w.WriteHeader(http.StatusNoContent)
	case streamLleno:
		s.c.rechazosStream.Add(1)
		s.noDisponible(w, ev.ID(), err)
	default:
		s.c.fallosPublicacion.Add(1)
		s.noDisponible(w, ev.ID(), err)
	}
}

func (s *servidor) rechazar(w http.ResponseWriter, motivo error) {
	s.c.rechazadas.Add(1)
	log.Printf("rechazo definitivo (422): %v", motivo)
	http.Error(w, motivo.Error(), http.StatusUnprocessableEntity)
}

func (s *servidor) noDisponible(w http.ResponseWriter, id string, causa error) {
	log.Printf("publicación fallida (503) de %s: %v", id, causa)
	http.Error(w, "mensajería no disponible", http.StatusServiceUnavailable)
}

// peticion es la lectura tal como llega. Los punteros permiten distinguir un
// campo ausente de un cero: un timestamp que falta no debe leerse como 1970.
type peticion struct {
	Fuente *string  `json:"fuente"`
	Origen *string  `json:"origen"`
	Valor  *float64 `json:"valor"`
	// El timestamp se decodifica directo como entero: encoding/json lee el
	// número con strconv.ParseInt, sin pasar por float64, y rechaza un número
	// con decimales o exponente (A5, Notas para la Fase III).
	Timestamp *int64 `json:"timestamp"`
}

// decodificar lee exactamente un objeto JSON con los cuatro campos de la
// lectura y ninguno más.
func decodificar(cuerpo io.Reader) (lectura.Lectura, error) {
	dec := json.NewDecoder(cuerpo)
	dec.DisallowUnknownFields()
	var p peticion
	if err := dec.Decode(&p); err != nil {
		return lectura.Lectura{}, err
	}
	if _, err := dec.Token(); !errors.Is(err, io.EOF) {
		return lectura.Lectura{}, errors.New("hay datos después del objeto")
	}
	switch {
	case p.Fuente == nil:
		return lectura.Lectura{}, errors.New("falta fuente")
	case p.Origen == nil:
		return lectura.Lectura{}, errors.New("falta origen")
	case p.Valor == nil:
		return lectura.Lectura{}, errors.New("falta valor")
	case p.Timestamp == nil:
		return lectura.Lectura{}, errors.New("falta timestamp")
	}
	return lectura.Lectura{Fuente: *p.Fuente, Origen: *p.Origen, Valor: *p.Valor, Timestamp: *p.Timestamp}, nil
}
