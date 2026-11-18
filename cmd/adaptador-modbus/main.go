// Adaptador Modbus TCP (A4, 4.3 y 4.4; A5, 5.2).
//
// Consulta los registros del equipo por polling, una vez por período, los
// decodifica según su configuración y envía una lectura por variable al núcleo
// por HTTP. Fija el timestamp al recibir la respuesta. No nombra, no escala ni
// conoce activos: eso lo hace el núcleo con el mapeo de la fuente.
//
// Si el núcleo no responde, las lecturas esperan en un buffer acotado en
// memoria; lleno, se descartan y se cuentan (paquete envio). Hasta A10 los
// contadores se escriben en el log; después se publican en NATS (A4, 4.8).
//
// Configuración por variable de entorno:
//
//	CONFIG            archivo YAML del adaptador (por defecto /etc/adaptador/modbus-01.yaml)
//	NUCLEO_URL        dirección del núcleo (por defecto http://nucleo:8080)
//	CAPACIDAD_BUFFER  lecturas pendientes como máximo (por defecto 10000)
package main

import (
	"context"
	"log"
	"os"
	"os/signal"
	"strconv"
	"syscall"
	"time"

	"github.com/simonvetter/modbus"

	"github.com/Mind-fever/Industrial-telemetry-data-pipeline/internal/envio"
)

const (
	timeoutModbus     = 1 * time.Second // tiempo máximo de una consulta al equipo
	timeoutNucleo     = 2 * time.Second // tiempo máximo de una petición al núcleo
	reintentoNucleo   = 1 * time.Second // espera entre intentos fallidos al núcleo
	periodoContadores = 10 * time.Second
)

func main() {
	cfg, err := cargarConfiguracion(variable("CONFIG", "/etc/adaptador/modbus-01.yaml"))
	if err != nil {
		log.Fatalf("configuración: %v", err)
	}
	capacidad, err := strconv.Atoi(variable("CAPACIDAD_BUFFER", "10000"))
	if err != nil || capacidad <= 0 {
		log.Fatalf("CAPACIDAD_BUFFER tiene que ser un entero positivo")
	}
	cliente, err := modbus.NewClient(&modbus.ClientConfiguration{URL: cfg.Servidor, Timeout: timeoutModbus})
	if err != nil {
		log.Fatalf("cliente Modbus: %v", err)
	}

	contadores := &envio.Contadores{}
	nucleo := variable("NUCLEO_URL", "http://nucleo:8080")
	a := &adaptador{
		cfg:      cfg,
		cliente:  cliente,
		enviador: envio.Nuevo(nucleo, capacidad, timeoutNucleo, reintentoNucleo, contadores),
		c:        contadores,
	}
	inicio, cantidad := cfg.bloque()
	log.Printf("adaptador %s: %d variables en %d registros desde %d, cada %s, hacia %s (buffer de %d)",
		cfg.Fuente, len(cfg.Registros), cantidad, inicio, cfg.Periodo, nucleo, capacidad)

	ctx, cancelar := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer cancelar()
	// terminado se cierra cuando el enviador deja de trabajar, para que el
	// informe final cuente bien las lecturas que quedaron sin confirmar.
	terminado := make(chan struct{})
	go func() {
		a.enviador.Ejecutar(ctx)
		close(terminado)
	}()

	consulta := time.NewTicker(cfg.Periodo)
	defer consulta.Stop()
	informe := time.NewTicker(periodoContadores)
	defer informe.Stop()
	for {
		select {
		case <-consulta.C:
			a.consultar()
		case <-informe.C:
			a.informar()
		case <-ctx.Done():
			<-terminado
			a.informar() // pendientes: lecturas que el núcleo no llegó a confirmar
			cliente.Close()
			log.Print("adaptador detenido")
			return
		}
	}
}

// informar escribe los contadores acumulados en el log.
func (a *adaptador) informar() {
	log.Printf("leidas=%d enviadas=%d rechazadas=%d descartadas=%d consultas_fallidas=%d pendientes=%d",
		a.leidas.Load(), a.c.Enviadas.Load(), a.c.Rechazadas.Load(), a.c.Descartadas.Load(),
		a.consultasFallidas.Load(), a.enviador.Pendientes())
}

func variable(nombre, porDefecto string) string {
	if v := os.Getenv(nombre); v != "" {
		return v
	}
	return porDefecto
}
