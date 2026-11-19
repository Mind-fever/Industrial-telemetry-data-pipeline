package main

import (
	"math"
	"sync"
	"time"

	"github.com/simonvetter/modbus"
)

// Mapa de registros de retención de la fuente modbus-01.
//
// La fuente representa un equipo que concentra diez dispositivos simulados,
// cada uno con tres variables en un bloque de cuatro registros consecutivos.
// El dispositivo i ocupa las direcciones 4*i a 4*i+3:
//
//	4*i     temperatura: entero con signo de 16 bits, en décimas de °C
//	4*i + 1 velocidad: entero sin signo de 16 bits, en rpm
//	4*i + 2 energía acumulada en Wh (no kWh), palabra alta
//	4*i + 3 energía acumulada en Wh, palabra baja
//
// La energía es un entero sin signo de 32 bits repartido en dos registros, con
// la palabra alta primero (orden "big-endian" también entre palabras). Es el caso
// de "un valor que ocupa dos registros" de A5, 5.2: el adaptador tiene que leer
// los dos y unirlos en ese orden.
//
// Los registros no llevan nombre ni unidad (A4, 4.4): las unidades de arriba son
// una decisión sobre la fuente simulada (A9), y el que las conoce y las lleva a
// unidades SI es el mapeo del núcleo (config/mapeos/modbus-01.yaml), no el
// adaptador.
const (
	dispositivos            = 10
	registrosPorDispositivo = 4
	totalRegistros          = dispositivos * registrosPorDispositivo
)

// Forma de las señales. Son funciones simples del tiempo, sin azar, para que las
// pruebas puedan comparar contra valores conocidos.
const (
	periodoOnda         = 300 * time.Second // período de las oscilaciones
	amplitudTemperatura = 2.0               // grados alrededor de la base
	amplitudVelocidad   = 50.0              // unidades alrededor de la base
)

// simulador guarda los registros y atiende las peticiones Modbus. Implementa la
// interfaz RequestHandler de la librería, que exige los cuatro métodos Handle.
type simulador struct {
	inicio time.Time

	// La librería atiende cada cliente en su propia gorrutina, y el bucle de
	// main actualiza los registros en otra: el mutex evita leer un bloque a
	// medio escribir.
	mu        sync.Mutex
	registros [totalRegistros]uint16
}

func nuevoSimulador(inicio time.Time) *simulador {
	s := &simulador{inicio: inicio}
	s.actualizar(inicio)
	return s
}

// actualizar recalcula todos los registros para el instante t.
func (s *simulador) actualizar(t time.Time) {
	segundos := t.Sub(s.inicio).Seconds()
	onda := math.Sin(2 * math.Pi * segundos / periodoOnda.Seconds())

	s.mu.Lock()
	defer s.mu.Unlock()
	for i := 0; i < dispositivos; i++ {
		base := i * registrosPorDispositivo
		temperatura := temperaturaBase(i) + amplitudTemperatura*onda
		velocidad := velocidadBase(i) + amplitudVelocidad*onda
		energia := energiaAcumulada(i, segundos)

		s.registros[base] = temperaturaARegistro(temperatura)
		s.registros[base+1] = uint16(math.Round(velocidad))
		s.registros[base+2], s.registros[base+3] = palabrasUint32(energia)
	}
}

// temperaturaBase va de -10 °C (dispositivo 0, una cámara de frío) a 80 °C
// (dispositivo 9). Incluir valores negativos ejercita el entero con signo.
func temperaturaBase(i int) float64 { return -10 + 10*float64(i) }

func velocidadBase(i int) float64 { return 1000 + 100*float64(i) }

// energiaAcumulada arranca en 100000*(i+1) Wh y crece i+1 Wh por segundo
// entero, así que nunca baja. El valor inicial ya supera 65535, por lo que la
// palabra alta y la baja son distintas desde el arranque y una inversión del
// orden de las palabras se nota.
func energiaAcumulada(i int, segundos float64) uint32 {
	inicial := uint32(100000 * (i + 1))
	return inicial + uint32(i+1)*uint32(segundos)
}

// temperaturaARegistro pasa grados a décimas y las guarda como entero con signo
// de 16 bits en complemento a dos: -5,0 °C es -50, que en el registro es 0xFFCE.
func temperaturaARegistro(celsius float64) uint16 {
	return uint16(int16(math.Round(celsius * 10)))
}

// palabrasUint32 separa un entero de 32 bits en palabra alta y palabra baja.
func palabrasUint32(v uint32) (alta, baja uint16) {
	return uint16(v >> 16), uint16(v)
}

// HandleHoldingRegisters responde la lectura de registros de retención. El
// simulador es de solo lectura: las escrituras se rechazan.
func (s *simulador) HandleHoldingRegisters(req *modbus.HoldingRegistersRequest) ([]uint16, error) {
	if req.IsWrite {
		return nil, modbus.ErrIllegalFunction
	}
	inicio := int(req.Addr)
	fin := inicio + int(req.Quantity)
	if fin > totalRegistros {
		return nil, modbus.ErrIllegalDataAddress
	}

	s.mu.Lock()
	defer s.mu.Unlock()
	// Se devuelve una copia: el arreglo puede cambiar mientras la librería
	// arma la respuesta.
	valores := make([]uint16, fin-inicio)
	copy(valores, s.registros[inicio:fin])
	return valores, nil
}

// Las otras tres tablas de Modbus no existen en este equipo.

func (s *simulador) HandleCoils(*modbus.CoilsRequest) ([]bool, error) {
	return nil, modbus.ErrIllegalFunction
}

func (s *simulador) HandleDiscreteInputs(*modbus.DiscreteInputsRequest) ([]bool, error) {
	return nil, modbus.ErrIllegalFunction
}

func (s *simulador) HandleInputRegisters(*modbus.InputRegistersRequest) ([]uint16, error) {
	return nil, modbus.ErrIllegalFunction
}
