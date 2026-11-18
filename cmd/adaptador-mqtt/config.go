package main

import (
	"errors"
	"fmt"
	"os"
	"strings"

	"go.yaml.in/yaml/v3"
)

// Formatos de timestamp que acepta el adaptador (A5, 5.3).
const (
	formatoRFC3339 = "rfc3339"
	formatoUnixS   = "unix_s"
	formatoUnixMs  = "unix_ms"
	formatoUnixNs  = "unix_ns"
	formatoNinguno = "ninguno" // la fuente no manda timestamp: lo pone el adaptador al recibir
)

// configuracion es el archivo YAML del adaptador: qué fuente es, a qué broker y
// topics se suscribe y cómo se lee el payload. Es configuración de adquisición:
// nombres canónicos, unidades y escalas están en el mapeo del núcleo (A4, 4.4).
type configuracion struct {
	Fuente    string   `yaml:"fuente"`
	Servidor  string   `yaml:"servidor"`
	ClienteID string   `yaml:"cliente_id"`
	Topics    []string `yaml:"topics"`
	Timestamp struct {
		Campo   string `yaml:"campo"`
		Formato string `yaml:"formato"`
	} `yaml:"timestamp"`
	// Campos son las mediciones esperadas en cada payload. Si falta una, se
	// rechaza y se cuenta (A5, 5.2).
	Campos []string `yaml:"campos"`
}

// cargarConfiguracion lee y valida el archivo. Si algo está mal, el adaptador
// no arranca.
func cargarConfiguracion(ruta string) (configuracion, error) {
	var cfg configuracion
	datos, err := os.ReadFile(ruta)
	if err != nil {
		return cfg, err
	}
	if err := yaml.Unmarshal(datos, &cfg); err != nil {
		return cfg, fmt.Errorf("%s: %w", ruta, err)
	}
	if err := cfg.validar(); err != nil {
		return cfg, fmt.Errorf("%s: %w", ruta, err)
	}
	return cfg, nil
}

func (c configuracion) validar() error {
	if c.Fuente == "" || c.Servidor == "" || c.ClienteID == "" {
		return errors.New("faltan fuente, servidor o cliente_id")
	}
	if len(c.Topics) == 0 {
		return errors.New("no hay topics para suscribirse")
	}
	vistos := map[string]bool{}
	for _, t := range c.Topics {
		// Lista explícita: un comodín recibiría topics ajenos al simulador,
		// como el de la comprobación de salud de Mosquitto.
		if t == "" || strings.ContainsAny(t, "#+") {
			return fmt.Errorf("topic %q: tiene que ser un topic concreto, sin comodines", t)
		}
		if vistos[t] {
			return fmt.Errorf("topic %q repetido", t)
		}
		vistos[t] = true
	}

	switch c.Timestamp.Formato {
	case formatoRFC3339, formatoUnixS, formatoUnixMs, formatoUnixNs:
		if c.Timestamp.Campo == "" {
			return errors.New("falta el campo del timestamp")
		}
	case formatoNinguno:
		if c.Timestamp.Campo != "" {
			return errors.New("con formato ninguno no se declara campo de timestamp")
		}
	default:
		return fmt.Errorf("formato de timestamp %q desconocido (rfc3339, unix_s, unix_ms, unix_ns o ninguno)", c.Timestamp.Formato)
	}

	if len(c.Campos) == 0 {
		return errors.New("no hay campos de medición")
	}
	vistos = map[string]bool{}
	for _, campo := range c.Campos {
		if campo == "" || vistos[campo] {
			return fmt.Errorf("campo de medición %q vacío o repetido", campo)
		}
		if campo == c.Timestamp.Campo {
			return fmt.Errorf("%q es el campo del timestamp, no una medición", campo)
		}
		vistos[campo] = true
	}
	return nil
}
