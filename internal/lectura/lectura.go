// Package lectura define la lectura: lo que cada adaptador envía al núcleo por
// la interfaz común (A4, 4.4, y A5, 5.2). La producen los dos adaptadores y la
// consume el núcleo (A9).
package lectura

// Ruta es la ruta HTTP del núcleo que recibe las lecturas, con el método POST.
// Es fija y la comparten los adaptadores y el núcleo.
const Ruta = "/lecturas"

// Lectura lleva una sola variable de una fuente, decodificada pero todavía sin
// nombre canónico, unidad ni escala: eso lo agrega el núcleo con el mapeo de la
// fuente (A5, 5.4).
type Lectura struct {
	// Fuente identifica la fuente en el prototipo, por ejemplo modbus-01.
	Fuente string `json:"fuente"`
	// Origen es la clave de la variable en la fuente: tabla y dirección del
	// registro en Modbus (holding:0), topic y campo en MQTT.
	Origen string `json:"origen"`
	// Valor es el número decodificado, sin escala.
	Valor float64 `json:"valor"`
	// Timestamp es el momento de la medición en nanosegundos Unix, UTC (A5,
	// 5.3). Es un entero y nunca pasa por float64, que no representa exacto un
	// número de 19 cifras.
	Timestamp int64 `json:"timestamp"`
}
