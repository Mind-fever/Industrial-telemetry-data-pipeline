package main

import (
	"errors"
	"fmt"
	"os"
	"time"

	"go.yaml.in/yaml/v3"
)

// Una petición Modbus de lectura de registros admite como máximo 125.
const maxRegistrosPorConsulta = 125

// configuracion es el archivo YAML del adaptador: qué fuente es, dónde está el
// equipo y qué registros leer. Es configuración de adquisición, no semántica:
// nombres, unidades y escalas están en el mapeo del núcleo (A4, 4.4).
type configuracion struct {
	Fuente    string        `yaml:"fuente"`
	Servidor  string        `yaml:"servidor"`
	Periodo   time.Duration `yaml:"periodo"`
	Registros []registro    `yaml:"registros"`
}

// registro es una variable del equipo: dónde empieza y cómo se interpreta.
type registro struct {
	Direccion uint16 `yaml:"direccion"`
	Tipo      string `yaml:"tipo"`
}

// registrosPorTipo devuelve cuántos registros de 16 bits ocupa cada tipo.
var registrosPorTipo = map[string]int{
	"int16":  1,
	"uint16": 1,
	"uint32": 2,
}

// cargarConfiguracion lee y valida el archivo. Si algo está mal, el adaptador
// no arranca: es mejor un error claro al inicio que lecturas equivocadas.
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
	if c.Fuente == "" || c.Servidor == "" {
		return errors.New("faltan fuente o servidor")
	}
	if c.Periodo <= 0 {
		return errors.New("el período de consulta tiene que ser positivo")
	}
	if len(c.Registros) == 0 {
		return errors.New("no hay registros para leer")
	}
	ocupado := map[int]bool{}
	for _, r := range c.Registros {
		n, ok := registrosPorTipo[r.Tipo]
		if !ok {
			return fmt.Errorf("registro %d: tipo %q desconocido (int16, uint16 o uint32)", r.Direccion, r.Tipo)
		}
		// Las direcciones Modbus van de 0 a 65535: un uint32 que empieza en la
		// última no tiene dónde poner su segunda palabra.
		if int(r.Direccion)+n-1 > 65535 {
			return fmt.Errorf("registro %d: un %s no entra antes de la dirección 65535", r.Direccion, r.Tipo)
		}
		for d := int(r.Direccion); d < int(r.Direccion)+n; d++ {
			if ocupado[d] {
				return fmt.Errorf("el registro %d está asignado a dos variables", d)
			}
			ocupado[d] = true
		}
	}
	if _, cantidad := c.bloque(); cantidad > maxRegistrosPorConsulta {
		return fmt.Errorf("los registros abarcan %d direcciones y una consulta admite %d", cantidad, maxRegistrosPorConsulta)
	}
	return nil
}

// bloque devuelve la primera dirección y la cantidad de registros que cubren
// todas las variables, para leerlas con una sola consulta.
func (c configuracion) bloque() (inicio uint16, cantidad int) {
	primero, ultimo := int(c.Registros[0].Direccion), 0
	for _, r := range c.Registros {
		if int(r.Direccion) < primero {
			primero = int(r.Direccion)
		}
		if fin := int(r.Direccion) + registrosPorTipo[r.Tipo]; fin > ultimo {
			ultimo = fin
		}
	}
	return uint16(primero), ultimo - primero
}
