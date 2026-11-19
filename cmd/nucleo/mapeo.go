package main

import (
	"bytes"
	"errors"
	"fmt"
	"io"
	"math"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"unicode"

	"go.yaml.in/yaml/v3"

	"github.com/Mind-fever/Industrial-telemetry-data-pipeline/internal/evento"
)

// archivoMapeo es un archivo YAML de config/mapeos/: una fuente y una entrada
// por variable (A5, 5.4).
type archivoMapeo struct {
	Fuente   string        `yaml:"fuente"`
	Entradas []entradaYAML `yaml:"entradas"`
}

// entradaYAML es una entrada tal como está escrita. Factor y desplazamiento
// son punteros para distinguir un campo ausente de un cero escrito: un
// desplazamiento olvidado no debe valer 0 sin que nadie se entere.
type entradaYAML struct {
	Origen         string   `yaml:"origen"`
	Activo         string   `yaml:"activo"`
	Variable       string   `yaml:"variable"`
	Unidad         string   `yaml:"unidad"`
	Factor         *float64 `yaml:"factor"`
	Desplazamiento *float64 `yaml:"desplazamiento"`
}

// entrada es una entrada ya validada, lista para transformar lecturas.
type entrada struct {
	Activo, Variable, Unidad string
	Factor, Desplazamiento   float64
}

// mapeos guarda, por fuente, la entrada de cada origen.
type mapeos map[string]map[string]entrada

// cargarMapeos lee todos los archivos .yaml del directorio y verifica las
// reglas de A5, 5.4. Si algo falla, devuelve un error que nombra el archivo y
// las entradas en conflicto, y el núcleo no arranca: es mejor eso que publicar
// eventos con un significado equivocado.
func cargarMapeos(dir string) (mapeos, error) {
	rutas, err := filepath.Glob(filepath.Join(dir, "*.yaml"))
	if err != nil {
		return nil, err
	}
	if len(rutas) == 0 {
		return nil, fmt.Errorf("no hay archivos .yaml en %s", dir)
	}
	sort.Strings(rutas)

	m := mapeos{}
	archivoDeFuente := map[string]string{} // fuente -> archivo que la definió
	unidades := map[string]usoDeUnidad{}   // variable -> primera unidad vista
	for _, ruta := range rutas {
		nombreArchivo := filepath.Base(ruta)
		a, err := leerArchivo(ruta)
		if err != nil {
			return nil, fmt.Errorf("%s: %w", nombreArchivo, err)
		}
		if otro, ok := archivoDeFuente[a.Fuente]; ok {
			return nil, fmt.Errorf("%s: la fuente %s ya está definida en %s", nombreArchivo, a.Fuente, otro)
		}
		archivoDeFuente[a.Fuente] = nombreArchivo

		entradas, err := validarArchivo(a)
		if err != nil {
			return nil, fmt.Errorf("%s: %w", nombreArchivo, err)
		}
		// Una unidad por variable, en todos los archivos.
		for _, e := range a.Entradas {
			previo, ok := unidades[e.Variable]
			if !ok {
				unidades[e.Variable] = usoDeUnidad{e.Unidad, nombreArchivo, e.Origen}
				continue
			}
			if previo.unidad != e.Unidad {
				return nil, fmt.Errorf("la variable %s tiene unidad %s en %s (origen %s) y %s en %s (origen %s): una variable tiene una sola unidad",
					e.Variable, previo.unidad, previo.archivo, previo.origen, e.Unidad, nombreArchivo, e.Origen)
			}
		}
		m[a.Fuente] = entradas
	}
	return m, nil
}

// usoDeUnidad recuerda dónde apareció por primera vez una variable, para poder
// nombrar las dos entradas si otra le asigna una unidad distinta.
type usoDeUnidad struct {
	unidad, archivo, origen string
}

// leerArchivo decodifica un archivo rechazando campos desconocidos: un
// "desplazamieto" mal escrito sería, si no, un campo ausente sin aviso.
func leerArchivo(ruta string) (archivoMapeo, error) {
	var a archivoMapeo
	datos, err := os.ReadFile(ruta)
	if err != nil {
		return a, err
	}
	dec := yaml.NewDecoder(bytes.NewReader(datos))
	dec.KnownFields(true)
	if err := dec.Decode(&a); err != nil {
		if errors.Is(err, io.EOF) {
			return a, errors.New("el archivo está vacío")
		}
		return a, err
	}
	// Un segundo documento YAML (separado por ---) se ignoraría en silencio.
	var resto any
	if err := dec.Decode(&resto); !errors.Is(err, io.EOF) {
		return a, errors.New("el archivo tiene más de un documento YAML")
	}
	return a, nil
}

// validarArchivo comprueba los campos de cada entrada y las dos reglas que se
// verifican dentro de una fuente (A5, 5.4): una entrada por origen y un origen
// por par de activo y variable.
func validarArchivo(a archivoMapeo) (map[string]entrada, error) {
	if !evento.NombreValido(a.Fuente) {
		return nil, fmt.Errorf("fuente %q: %s", a.Fuente, reglaNombres)
	}
	if len(a.Entradas) == 0 {
		return nil, errors.New("no tiene entradas")
	}
	entradas := map[string]entrada{}
	origenDePar := map[string]string{} // "activo variable" -> origen
	for i, e := range a.Entradas {
		if err := validarEntrada(e); err != nil {
			return nil, fmt.Errorf("entrada %d (origen %q): %w", i+1, e.Origen, err)
		}
		if _, ok := entradas[e.Origen]; ok {
			return nil, fmt.Errorf("el origen %s aparece más de una vez: una lectura tendría dos eventos posibles", e.Origen)
		}
		par := e.Activo + " " + e.Variable
		if otro, ok := origenDePar[par]; ok {
			return nil, fmt.Errorf("el activo %s y la variable %s salen de %s y de %s: dos datos distintos escribirían el mismo punto",
				e.Activo, e.Variable, otro, e.Origen)
		}
		origenDePar[par] = e.Origen
		entradas[e.Origen] = entrada{
			Activo:         e.Activo,
			Variable:       e.Variable,
			Unidad:         e.Unidad,
			Factor:         *e.Factor,
			Desplazamiento: *e.Desplazamiento,
		}
	}
	return entradas, nil
}

const reglaNombres = "solo minúsculas sin tildes, dígitos, guion y guion bajo (A5, 5.3)"

func validarEntrada(e entradaYAML) error {
	if e.Origen == "" {
		return errors.New("falta el origen")
	}
	if !evento.NombreValido(e.Activo) {
		return fmt.Errorf("activo %q: %s", e.Activo, reglaNombres)
	}
	if !evento.NombreValido(e.Variable) {
		return fmt.Errorf("variable %q: %s", e.Variable, reglaNombres)
	}
	if err := validarUnidad(e.Unidad); err != nil {
		return err
	}
	if e.Factor == nil {
		return errors.New("falta el factor")
	}
	if *e.Factor == 0 || math.IsNaN(*e.Factor) || math.IsInf(*e.Factor, 0) {
		return fmt.Errorf("el factor tiene que ser finito y distinto de cero (es %v)", *e.Factor)
	}
	if e.Desplazamiento == nil {
		return errors.New("falta el desplazamiento (si no hay, se escribe 0)")
	}
	if math.IsNaN(*e.Desplazamiento) || math.IsInf(*e.Desplazamiento, 0) {
		return fmt.Errorf("el desplazamiento tiene que ser finito (es %v)", *e.Desplazamiento)
	}
	return nil
}

// validarUnidad exige un símbolo sin espacios, comas ni signos igual, que
// InfluxDB obligaría a escapar en una etiqueta (A5, 5.3).
func validarUnidad(u string) error {
	if u == "" {
		return errors.New("falta la unidad (las adimensionales usan 1)")
	}
	if strings.ContainsAny(u, ",=") || strings.IndexFunc(u, unicode.IsSpace) >= 0 {
		return fmt.Errorf("unidad %q: sin espacios, comas ni signos igual; una compuesta usa punto medio (N·m)", u)
	}
	return nil
}
