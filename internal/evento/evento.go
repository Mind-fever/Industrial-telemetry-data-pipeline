// Package evento define el evento canónico, el MDC (A5, 5.3): lo que el núcleo
// publica en la mensajería después de aplicar el mapeo de la fuente. Lo produce
// el núcleo (A9) y lo consume el módulo de persistencia (A10).
package evento

import (
	"regexp"
	"strconv"
)

// Evento es una medición ya expresada en términos canónicos. Después del
// núcleo no queda nada que dependa del protocolo de la fuente.
type Evento struct {
	// Fuente identifica la fuente, igual que en la lectura (por ejemplo modbus-01).
	Fuente string `json:"fuente"`
	// Activo es el equipo al que pertenece la variable (por ejemplo equipo-1).
	Activo string `json:"activo"`
	// Variable es el nombre canónico de la variable (por ejemplo temperatura).
	Variable string `json:"variable"`
	// Unidad es la unidad canónica de la variable, con símbolo del SI.
	Unidad string `json:"unidad"`
	// Valor está en la unidad canónica, ya escalado.
	Valor float64 `json:"valor"`
	// Timestamp es el de la lectura, sin cambios: nanosegundos Unix, UTC.
	Timestamp int64 `json:"timestamp"`
}

// nombre es el alfabeto de A5, 5.3 para fuente, activo y variable: minúsculas
// sin tildes, dígitos, guion y guion bajo.
var nombre = regexp.MustCompile(`^[a-z0-9_-]+$`)

// NombreValido dice si s respeta el alfabeto de los nombres de A5, 5.3. El
// identificador de ID depende de esta regla: como ningún nombre válido contiene
// dos puntos, el separador no puede aparecer dentro de un campo.
func NombreValido(s string) bool {
	return nombre.MatchString(s)
}

// ID devuelve el identificador del evento para el encabezado Nats-Msg-Id: los
// cuatro campos de la identidad de A5, 5.3 (fuente, activo, variable y
// timestamp), unidos con dos puntos. Por ejemplo:
//
//	modbus-01:horno-1:temperatura:1794830400000000000
//
// No se usa guion como separador porque los nombres admiten guion: "a-b" y "c"
// darían el mismo texto que "a" y "b-c". La unidad no forma parte de la
// identidad (cada variable tiene una sola, A5, 5.4).
func (e Evento) ID() string {
	return e.Fuente + ":" + e.Activo + ":" + e.Variable + ":" + strconv.FormatInt(e.Timestamp, 10)
}
