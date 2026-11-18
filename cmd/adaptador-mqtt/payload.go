package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math"
	"regexp"
	"sort"
	"strconv"
	"time"

	"github.com/Mind-fever/Industrial-telemetry-data-pipeline/internal/lectura"
)

// rechazo es un campo del payload que no se pudo convertir en lectura.
type rechazo struct {
	Campo  string
	Motivo string
}

// Límites de un timestamp en nanosegundos int64: aproximadamente de 1677 a
// 2262. Fuera de ese rango no se puede representar (A5, 5.3).
var (
	tsMinimo = time.Unix(0, math.MinInt64)
	tsMaximo = time.Unix(0, math.MaxInt64)
)

// decodificar parte un payload en una lectura por campo de medición (A5, 5.2).
//
// Regla de conteo, en este punto: cada campo presente (salvo el del timestamp)
// y cada campo esperado que falte produce exactamente una lectura o un
// rechazo. Un campo no declarado que sea número o booleano también sale como
// lectura: el núcleo decide con su mapeo si lo acepta (A5, 5.4).
//
// Si el timestamp declarado es inválido, se rechazan todos los campos: nunca se
// reemplaza por la hora de recepción, que daría a una reentrega otra identidad.
// Si el JSON es ilegible, solo se conocen los campos esperados y se rechazan esos.
func decodificar(cfg configuracion, topic string, payload []byte, recepcion time.Time) ([]lectura.Lectura, []rechazo) {
	campos, err := leerJSON(payload)
	if err != nil {
		return nil, rechazarTodos(cfg.Campos, "JSON ilegible: "+err.Error())
	}

	nombres := nombresDeMedicion(cfg, campos)

	var ts int64
	if cfg.Timestamp.Formato == formatoNinguno {
		ts = recepcion.UnixNano()
	} else {
		ts, err = leerTimestamp(campos[cfg.Timestamp.Campo], cfg.Timestamp.Formato)
		if err != nil {
			return nil, rechazarTodos(nombres, fmt.Sprintf("timestamp inválido en %q: %v", cfg.Timestamp.Campo, err))
		}
	}

	var lecturas []lectura.Lectura
	var rechazos []rechazo
	for _, nombre := range nombres {
		valor, err := leerValor(campos, nombre)
		if err != nil {
			rechazos = append(rechazos, rechazo{Campo: nombre, Motivo: err.Error()})
			continue
		}
		lecturas = append(lecturas, lectura.Lectura{
			Fuente:    cfg.Fuente,
			Origen:    topic + ":" + nombre,
			Valor:     valor,
			Timestamp: ts,
		})
	}
	return lecturas, rechazos
}

// leerJSON decodifica un objeto JSON. UseNumber deja cada número como texto,
// para que un timestamp entero nunca pase por float64 (A5, 5.3).
func leerJSON(payload []byte) (map[string]any, error) {
	dec := json.NewDecoder(bytes.NewReader(payload))
	dec.UseNumber()
	var campos map[string]any
	if err := dec.Decode(&campos); err != nil {
		return nil, err
	}
	if campos == nil {
		return nil, errors.New("no es un objeto")
	}
	if _, err := dec.Token(); err != io.EOF {
		return nil, errors.New("hay datos después del objeto")
	}
	return campos, nil
}

// nombresDeMedicion une los campos esperados con los presentes, sin el del
// timestamp, en orden alfabético para que el resultado no dependa del orden
// en que Go recorre el mapa.
func nombresDeMedicion(cfg configuracion, campos map[string]any) []string {
	todos := map[string]bool{}
	for _, c := range cfg.Campos {
		todos[c] = true
	}
	for c := range campos {
		if c != cfg.Timestamp.Campo {
			todos[c] = true
		}
	}
	nombres := make([]string, 0, len(todos))
	for c := range todos {
		nombres = append(nombres, c)
	}
	sort.Strings(nombres)
	return nombres
}

// leerValor convierte un campo en número: los números tal cual y los booleanos
// en 0 o 1 (A5, 5.2).
func leerValor(campos map[string]any, nombre string) (float64, error) {
	v, ok := campos[nombre]
	if !ok {
		return 0, errors.New("falta el campo")
	}
	switch x := v.(type) {
	case json.Number:
		f, err := strconv.ParseFloat(string(x), 64)
		if err != nil || math.IsInf(f, 0) {
			return 0, fmt.Errorf("número fuera de rango: %s", x)
		}
		return f, nil
	case bool:
		if x {
			return 1, nil
		}
		return 0, nil
	default:
		return 0, fmt.Errorf("no es número ni booleano: %v", v)
	}
}

// leerTimestamp convierte el timestamp del payload a nanosegundos Unix en UTC.
// La conversión depende solo del payload: una copia del mismo mensaje da el
// mismo timestamp (A5, 5.3).
func leerTimestamp(v any, formato string) (int64, error) {
	if v == nil {
		return 0, errors.New("falta el campo")
	}
	if formato == formatoRFC3339 {
		texto, ok := v.(string)
		if !ok {
			return 0, errors.New("tiene que ser texto RFC 3339")
		}
		return leerRFC3339(texto)
	}

	numero, ok := v.(json.Number)
	if !ok {
		return 0, errors.New("tiene que ser un número entero")
	}
	// ParseInt rechaza decimales y exponentes: el número se lee como entero.
	n, err := strconv.ParseInt(string(numero), 10, 64)
	if err != nil {
		return 0, fmt.Errorf("%s no es un entero de 64 bits", numero)
	}
	var factor int64
	switch formato {
	case formatoUnixS:
		factor = 1_000_000_000
	case formatoUnixMs:
		factor = 1_000_000
	default:
		factor = 1
	}
	if n > math.MaxInt64/factor || n < math.MinInt64/factor {
		return 0, fmt.Errorf("%s no entra en nanosegundos de 64 bits", numero)
	}
	return n * factor, nil
}

// formaRFC3339 es la forma que admite el adaptador: decimales con punto, como
// máximo nueve (un nanosegundo), y zona Z o ±hh:mm con hora de 00 a 23 y
// minutos de 00 a 59. Hace falta porque time.Parse de Go acepta formas que
// RFC 3339 no admite (coma decimal, más de nueve decimales, que trunca, o
// zonas como +24:00) en lugar de rechazarlas.
var formaRFC3339 = regexp.MustCompile(`^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d{1,9})?(Z|[+-]([01]\d|2[0-3]):[0-5]\d)$`)

// leerRFC3339 exige la forma de arriba y deja a time.Parse validar el
// calendario (mes, día, hora). La fecha tiene que entrar en nanosegundos int64.
func leerRFC3339(texto string) (int64, error) {
	if !formaRFC3339.MatchString(texto) {
		return 0, fmt.Errorf("%q no es RFC 3339 con zona horaria y como máximo nueve decimales", texto)
	}
	t, err := time.Parse(time.RFC3339Nano, texto)
	if err != nil {
		return 0, fmt.Errorf("%q no es RFC 3339 con zona horaria", texto)
	}
	if t.Before(tsMinimo) || t.After(tsMaximo) {
		return 0, fmt.Errorf("%q no entra en nanosegundos de 64 bits", texto)
	}
	return t.UnixNano(), nil
}

func rechazarTodos(nombres []string, motivo string) []rechazo {
	rechazos := make([]rechazo, len(nombres))
	for i, n := range nombres {
		rechazos[i] = rechazo{Campo: n, Motivo: motivo}
	}
	return rechazos
}
