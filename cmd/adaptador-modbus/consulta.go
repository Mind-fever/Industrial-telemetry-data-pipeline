package main

import (
	"fmt"
	"log"
	"strconv"
	"sync/atomic"
	"time"

	"github.com/simonvetter/modbus"

	"github.com/Mind-fever/Industrial-telemetry-data-pipeline/internal/envio"
	"github.com/Mind-fever/Industrial-telemetry-data-pipeline/internal/lectura"
)

// adaptador consulta el equipo y entrega las lecturas al enviador.
type adaptador struct {
	cfg      configuracion
	cliente  *modbus.ModbusClient
	enviador *envio.Enviador
	c        *envio.Contadores

	leidas            atomic.Uint64 // lecturas generadas a partir de consultas exitosas
	consultasFallidas atomic.Uint64 // consultas Modbus que no obtuvieron respuesta

	conectado bool
	enFalla   bool // para registrar en el log solo el cambio de estado
}

// consultar hace una consulta Modbus y encola una lectura por variable. Una
// consulta fallida se cuenta y no genera lecturas: no hay dato que entregar.
func (a *adaptador) consultar() {
	if !a.conectado {
		if err := a.cliente.Open(); err != nil {
			a.contarFallo(err)
			return
		}
		a.conectado = true
	}

	inicio, cantidad := a.cfg.bloque()
	regs, err := a.cliente.ReadRegisters(inicio, uint16(cantidad), modbus.HOLDING_REGISTER)
	if err != nil {
		// La librería no reconecta sola: se cierra y la próxima consulta abre
		// una conexión nueva.
		a.cliente.Close()
		a.conectado = false
		a.contarFallo(err)
		return
	}
	// El timestamp se fija acá, una sola vez por consulta, apenas llega la
	// respuesta, y nadie lo cambia después (A4, 4.4). Todas las variables de
	// la consulta comparten el mismo instante.
	ts := time.Now().UnixNano()
	if a.enFalla {
		log.Print("consultas Modbus restablecidas")
		a.enFalla = false
	}

	for _, r := range a.cfg.Registros {
		valor, err := decodificar(regs, inicio, r)
		if err != nil {
			// Lo que no se puede decodificar no se envía y se cuenta (A5, 5.2).
			a.c.Rechazadas.Add(1)
			log.Printf("registro %d: %v", r.Direccion, err)
			continue
		}
		a.leidas.Add(1)
		a.enviador.Encolar(lectura.Lectura{
			Fuente:    a.cfg.Fuente,
			Origen:    "holding:" + strconv.Itoa(int(r.Direccion)),
			Valor:     valor,
			Timestamp: ts,
		})
	}
}

// contarFallo suma la consulta fallida. Solo la primera de una racha va al log,
// para no escribir una línea por segundo mientras el equipo no responde.
func (a *adaptador) contarFallo(err error) {
	a.consultasFallidas.Add(1)
	if !a.enFalla {
		log.Printf("consulta Modbus fallida, se reintenta en cada período: %v", err)
		a.enFalla = true
	}
}

// decodificar interpreta el registro r dentro del bloque leído desde inicio.
// No aplica escala: el valor sale tal como lo guarda el equipo (A5, 5.2).
func decodificar(bloque []uint16, inicio uint16, r registro) (float64, error) {
	i := int(r.Direccion) - int(inicio)
	if i < 0 || i+registrosPorTipo[r.Tipo] > len(bloque) {
		return 0, fmt.Errorf("la respuesta no incluye el registro (llegaron %d)", len(bloque))
	}
	switch r.Tipo {
	case "int16":
		return float64(int16(bloque[i])), nil
	case "uint16":
		return float64(bloque[i]), nil
	case "uint32":
		// Palabra alta primero, el orden del equipo simulado.
		return float64(uint32(bloque[i])<<16 | uint32(bloque[i+1])), nil
	default:
		return 0, fmt.Errorf("tipo %q desconocido", r.Tipo)
	}
}
