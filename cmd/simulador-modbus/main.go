// Simulador Modbus TCP del entorno simulado (A4, 4.3).
//
// Expone los registros de retención de la fuente modbus-01: un equipo que
// concentra diez dispositivos simulados de tres variables cada uno (temperatura,
// velocidad y energía acumulada), según el supuesto de carga de A2. Los
// registros cambian con el tiempo y no llevan nombre ni unidad (A4, 4.4).
// El mapa de registros está en registros.go.
//
// No forma parte del middleware: no tiene límite de recursos (A6, 6.6).
//
// Configuración por variable de entorno:
//
//	SIMULADOR_ESCUCHA  dirección de escucha (por defecto tcp://0.0.0.0:5020)
package main

import (
	"context"
	"log"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/simonvetter/modbus"
)

// Cada cuánto se recalculan los registros. Coincide con el período de consulta
// previsto para el adaptador, así cada consulta encuentra valores nuevos.
const periodoActualizacion = 1 * time.Second

func main() {
	escucha := os.Getenv("SIMULADOR_ESCUCHA")
	if escucha == "" {
		escucha = "tcp://0.0.0.0:5020"
	}

	sim := nuevoSimulador(time.Now())
	srv, err := modbus.NewServer(&modbus.ServerConfiguration{
		URL:        escucha,
		Timeout:    30 * time.Second, // cierra conexiones inactivas
		MaxClients: 5,
	}, sim)
	if err != nil {
		log.Fatalf("configuración del servidor Modbus: %v", err)
	}
	if err := srv.Start(); err != nil {
		log.Fatalf("arranque del servidor Modbus: %v", err)
	}
	log.Printf("simulador Modbus escuchando en %s: %d dispositivos, %d registros de retención",
		escucha, dispositivos, totalRegistros)

	// Docker detiene el contenedor con SIGTERM: se cierra el servidor y se sale.
	ctx, cancelar := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer cancelar()

	ticker := time.NewTicker(periodoActualizacion)
	defer ticker.Stop()
	for {
		select {
		case t := <-ticker.C:
			sim.actualizar(t)
		case <-ctx.Done():
			if err := srv.Stop(); err != nil {
				log.Printf("cierre del servidor Modbus: %v", err)
			}
			log.Print("simulador Modbus detenido")
			return
		}
	}
}
