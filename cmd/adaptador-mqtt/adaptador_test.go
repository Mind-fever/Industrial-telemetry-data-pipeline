package main

import (
	"fmt"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/Mind-fever/Industrial-telemetry-data-pipeline/internal/envio"
)

// TestMensajeInvalidoNoEncolaYCuenta recorre procesar con el enviador real: el
// payload de timestamp inválido con dos campos deja cero lecturas pendientes y
// dos rechazadas en el contador del adaptador.
func TestMensajeInvalidoNoEncolaYCuenta(t *testing.T) {
	c := &envio.Contadores{}
	a := &adaptador{
		cfg:      configDe(formatoRFC3339, "presion_bar", "en_marcha"),
		c:        c,
		enviador: envio.Nuevo("http://no-se-usa", 10, time.Second, time.Second, c),
	}

	a.procesar(topicPrueba, []byte(`{"ts":"2026-11-16 09:00","presion_bar":1.2,"en_marcha":true}`), time.Now())

	if a.enviador.Pendientes() != 0 || c.Rechazadas.Load() != 2 || a.leidas.Load() != 0 || a.recibidos.Load() != 1 {
		t.Errorf("pendientes %d, rechazadas %d, leídas %d, recibidos %d; quiero 0, 2, 0 y 1",
			a.enviador.Pendientes(), c.Rechazadas.Load(), a.leidas.Load(), a.recibidos.Load())
	}
}

func TestMensajeValidoEncolaUnaLecturaPorCampo(t *testing.T) {
	c := &envio.Contadores{}
	a := &adaptador{
		cfg:      configDe(formatoRFC3339, "presion_bar", "temperatura_c", "en_marcha"),
		c:        c,
		enviador: envio.Nuevo("http://no-se-usa", 10, time.Second, time.Second, c),
	}

	a.procesar(topicPrueba, []byte(`{"ts":"2026-11-16T09:00:00.250-03:00","presion_bar":1.25,"temperatura_c":42,"en_marcha":true}`), time.Now())

	if a.enviador.Pendientes() != 3 || a.leidas.Load() != 3 || c.Rechazadas.Load() != 0 {
		t.Errorf("pendientes %d, leídas %d, rechazadas %d; quiero 3, 3 y 0",
			a.enviador.Pendientes(), a.leidas.Load(), c.Rechazadas.Load())
	}
}

func TestConfiguracionDeMqtt01(t *testing.T) {
	cfg, err := cargarConfiguracion("../../config/adaptadores/mqtt-01.yaml")
	if err != nil {
		t.Fatal(err)
	}
	if len(cfg.Topics) != 10 {
		t.Fatalf("%d topics, quiero 10", len(cfg.Topics))
	}
	// Los diez topics del simulador MQTT, en orden (cmd/simulador-mqtt/payload.go).
	for i, topic := range cfg.Topics {
		if quiero := fmt.Sprintf("planta/linea1/compresor-%d", i+1); topic != quiero {
			t.Errorf("topic %d: %q, quiero %q", i, topic, quiero)
		}
	}
	if cfg.Timestamp.Campo != "ts" || cfg.Timestamp.Formato != formatoRFC3339 {
		t.Errorf("timestamp %+v; quiero ts en rfc3339", cfg.Timestamp)
	}
	// Los tres campos de medición del payload del simulador
	// (cmd/simulador-mqtt/payload.go, tipo mensaje), sin exigir orden.
	quiero := map[string]bool{"presion_bar": true, "temperatura_c": true, "en_marcha": true}
	if len(cfg.Campos) != len(quiero) {
		t.Fatalf("campos %v; quiero %v", cfg.Campos, quiero)
	}
	for _, c := range cfg.Campos {
		if !quiero[c] {
			t.Errorf("campo %q no está en el payload del simulador", c)
		}
	}
}

func TestConfiguracionInvalidaNoArranca(t *testing.T) {
	base := "fuente: mqtt-01\nservidor: mqtt://mosquitto:1883\ncliente_id: a\n"
	ts := "timestamp: {campo: ts, formato: rfc3339}\ncampos: [presion_bar]\n"
	casos := map[string]string{
		"comodín +":           base + "topics: [planta/linea1/+]\n" + ts,
		"comodín #":           base + "topics: ['#']\n" + ts,
		"topic repetido":      base + "topics: [a, a]\n" + ts,
		"formato desconocido": base + "topics: [a]\ntimestamp: {campo: ts, formato: iso}\ncampos: [presion_bar]\n",
		"sin campo de ts":     base + "topics: [a]\ntimestamp: {formato: rfc3339}\ncampos: [presion_bar]\n",
		"ts como medición":    base + "topics: [a]\ntimestamp: {campo: ts, formato: rfc3339}\ncampos: [ts]\n",
		"sin campos":          base + "topics: [a]\ntimestamp: {campo: ts, formato: rfc3339}\n",
	}
	for nombre, contenido := range casos {
		ruta := filepath.Join(t.TempDir(), "config.yaml")
		if err := os.WriteFile(ruta, []byte(contenido), 0o600); err != nil {
			t.Fatal(err)
		}
		if _, err := cargarConfiguracion(ruta); err == nil {
			t.Errorf("%s: la configuración se aceptó", nombre)
		}
	}
}
