// Adaptador Modbus TCP (A4, 4.3 y 4.4; A5, 5.2).
//
// Consulta los registros del equipo por polling, una vez por período, los
// decodifica según su configuración y envía una lectura por variable al núcleo
// por HTTP. Fija el timestamp al recibir la respuesta. No nombra, no escala ni
// conoce activos: eso lo hace el núcleo con el mapeo de la fuente.
//
// Si el núcleo no responde, las lecturas esperan en un buffer acotado en
// memoria; lleno, se descartan y se cuentan (paquete envio). Los contadores van
// al log y, directo a NATS sin pasar por el núcleo, al stream de métricas cada
// 10 s (A4, 4.8; internal/metricas). El adaptador arranca y adquiere aunque
// NATS no esté.
//
// Configuración por variable de entorno:
//
//	CONFIG            archivo YAML del adaptador (por defecto /etc/adaptador/modbus-01.yaml)
//	NUCLEO_URL        dirección del núcleo (por defecto http://nucleo:8080)
//	CAPACIDAD_BUFFER  lecturas pendientes como máximo (por defecto 10000)
//	NATS_URL          servidor NATS para las métricas (por defecto nats://nats:4222)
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
	"github.com/Mind-fever/Industrial-telemetry-data-pipeline/internal/metricas"
)

const (
	timeoutModbus   = 1 * time.Second // tiempo máximo de una consulta al equipo
	timeoutNucleo   = 2 * time.Second // tiempo máximo de una petición al núcleo
	reintentoNucleo = 1 * time.Second // espera entre intentos fallidos al núcleo
	periodoMetricas = 10 * time.Second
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

	componente := "adaptador-" + cfg.Fuente
	conexion, publicar := metricas.ConectarEnSegundoPlano(variable("NATS_URL", "nats://nats:4222"), componente)
	arranque := time.Now().UnixNano()
	// El arranque identifica a este proceso en sus muestras: si cambia, el
	// adaptador se reinició.
	log.Printf("adaptador %s: arranque=%d", componente, arranque)
	var pub *metricas.Publicador
	pub = metricas.Nuevo(metricas.Config{
		Componente: componente,
		Periodo:    periodoMetricas,
		Conectado:  conexion.Conectado,
		Publicar:   publicar,
		Tomar: func(ts int64) []metricas.Muestra {
			return []metricas.Muestra{a.muestra(componente, arranque, pub.NoPublicadas(), ts)}
		},
	})

	ctx, cancelar := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer cancelar()
	pub.Arrancar(ctx)
	// terminado se cierra cuando el enviador deja de trabajar, para que el
	// informe final cuente bien las lecturas que quedaron sin confirmar.
	terminado := make(chan struct{})
	go func() {
		a.enviador.Ejecutar(ctx)
		close(terminado)
	}()

	consulta := time.NewTicker(cfg.Periodo)
	defer consulta.Stop()
	for {
		select {
		case <-consulta.C:
			a.consultar()
		case <-ctx.Done():
			<-terminado
			pub.Final() // pendientes: lecturas que el núcleo no llegó a confirmar
			cliente.Close()
			log.Print("adaptador detenido")
			return
		}
	}
}

// muestra escribe los contadores en el log y arma la muestra con los mismos
// valores. pendientes es un valor instantáneo (lecturas en el buffer), no un
// contador acumulativo, aunque viaje en la misma medición.
func (a *adaptador) muestra(componente string, arranque int64, noPublicadas uint64, ts int64) metricas.Muestra {
	m := metricas.Muestra{
		Medicion:  "contadores",
		Etiquetas: map[string]string{"componente": componente},
		Enteros: map[string]int64{
			"leidas":                 metricas.Entero(a.leidas.Load()),
			"enviadas":               metricas.Entero(a.c.Enviadas.Load()),
			"rechazadas":             metricas.Entero(a.c.Rechazadas.Load()),
			"descartadas":            metricas.Entero(a.c.Descartadas.Load()),
			"consultas_fallidas":     metricas.Entero(a.consultasFallidas.Load()),
			"pendientes":             int64(a.enviador.Pendientes()),
			"metricas_no_publicadas": metricas.Entero(noPublicadas),
			"arranque":               arranque,
		},
		Timestamp: ts,
	}
	e := m.Enteros
	log.Printf("leidas=%d enviadas=%d rechazadas=%d descartadas=%d consultas_fallidas=%d pendientes=%d metricas_no_publicadas=%d",
		e["leidas"], e["enviadas"], e["rechazadas"], e["descartadas"], e["consultas_fallidas"], e["pendientes"], e["metricas_no_publicadas"])
	return m
}

func variable(nombre, porDefecto string) string {
	if v := os.Getenv(nombre); v != "" {
		return v
	}
	return porDefecto
}
