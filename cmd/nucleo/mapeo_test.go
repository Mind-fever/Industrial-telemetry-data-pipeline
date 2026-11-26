package main

import (
	"fmt"
	"math"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"go.yaml.in/yaml/v3"

	"github.com/Mind-fever/Industrial-telemetry-data-pipeline/internal/lectura"
)

// dirMapeosDesplegados es la carpeta que monta Compose. Solo las pruebas de
// este archivo la leen: son las que verifican la configuración desplegada, y
// por eso cambian cuando se suma o se quita una fuente (A11). Las demás
// pruebas del núcleo usan testdata/ejemplo-a5.
const dirMapeosDesplegados = "../../config/mapeos"

func TestMapeosDesplegadosSonValidos(t *testing.T) {
	m, err := cargarMapeos(dirMapeosDesplegados)
	if err != nil {
		t.Fatal(err)
	}
	if len(m["modbus-01"]) != 30 || len(m["mqtt-01"]) != 30 {
		t.Fatalf("se esperaban 30 entradas por fuente: modbus-01=%d mqtt-01=%d", len(m["modbus-01"]), len(m["mqtt-01"]))
	}
}

// Las escalas del mapeo de modbus-01 corresponden a las unidades de origen de
// la fuente simulada: décimas de °C, rpm y Wh.
func TestEscalasDeModbus(t *testing.T) {
	m, err := cargarMapeos(dirMapeosDesplegados)
	if err != nil {
		t.Fatal(err)
	}
	casos := []struct {
		origen, variable, unidad string
		factor                   float64
	}{
		{"holding:0", "temperatura", "°C", 0.1},
		{"holding:1", "velocidad", "rad/s", 2 * math.Pi / 60},
		{"holding:2", "energia", "J", 3600},
	}
	for _, c := range casos {
		e := m["modbus-01"][c.origen]
		if e.Activo != "equipo-1" || e.Variable != c.variable || e.Unidad != c.unidad || e.Factor != c.factor || e.Desplazamiento != 0 {
			t.Errorf("%s: %+v", c.origen, e)
		}
	}
}

// El mapeo desplegado lleva el mismo registro a equipo-1, no a horno-1.
func TestMapeoDesplegadoUsaEquipo1(t *testing.T) {
	m := cargar(t, dirMapeosDesplegados)
	ev, err := m.transformar(lectura.Lectura{Fuente: "modbus-01", Origen: "holding:0", Valor: 235, Timestamp: 1794830400000000000})
	if err != nil {
		t.Fatal(err)
	}
	if ev.Activo != "equipo-1" || ev.Variable != "temperatura" || ev.Unidad != "°C" || ev.Valor != 23.5 {
		t.Fatalf("evento inesperado: %+v", ev)
	}
	if got, want := ev.ID(), "modbus-01:equipo-1:temperatura:1794830400000000000"; got != want {
		t.Fatalf("ID = %q, se esperaba %q", got, want)
	}
}

// Prueba cruzada: cada origen que pueden producir las configuraciones de los
// adaptadores tiene entrada en el mapeo de su fuente, y el mapeo no tiene
// entradas que ningún adaptador produzca. Se arman los orígenes igual que los
// adaptadores: holding:dirección en Modbus y topic:campo en MQTT.
func TestMapeosCubrenLosOrigenesDeLosAdaptadores(t *testing.T) {
	m, err := cargarMapeos(dirMapeosDesplegados)
	if err != nil {
		t.Fatal(err)
	}

	var modbus struct {
		Fuente    string `yaml:"fuente"`
		Registros []struct {
			Direccion int `yaml:"direccion"`
		} `yaml:"registros"`
	}
	leerYAML(t, "../../config/adaptadores/modbus-01.yaml", &modbus)
	var mqtt struct {
		Fuente string   `yaml:"fuente"`
		Topics []string `yaml:"topics"`
		Campos []string `yaml:"campos"`
	}
	leerYAML(t, "../../config/adaptadores/mqtt-01.yaml", &mqtt)

	origenes := map[string][]string{}
	for _, r := range modbus.Registros {
		origenes[modbus.Fuente] = append(origenes[modbus.Fuente], fmt.Sprintf("holding:%d", r.Direccion))
	}
	for _, topic := range mqtt.Topics {
		for _, campo := range mqtt.Campos {
			origenes[mqtt.Fuente] = append(origenes[mqtt.Fuente], topic+":"+campo)
		}
	}

	total := 0
	for fuente, lista := range origenes {
		entradas, ok := m[fuente]
		if !ok {
			t.Fatalf("la fuente %s no tiene mapeo", fuente)
		}
		for _, o := range lista {
			if _, ok := entradas[o]; !ok {
				t.Errorf("%s: el origen %s no tiene entrada", fuente, o)
			}
		}
		if len(entradas) != len(lista) {
			t.Errorf("%s: el mapeo tiene %d entradas y el adaptador produce %d orígenes", fuente, len(entradas), len(lista))
		}
		total += len(lista)
	}
	if total != 60 {
		t.Fatalf("se esperaban 60 orígenes, hay %d", total)
	}
}

func leerYAML(t *testing.T, ruta string, destino any) {
	t.Helper()
	datos, err := os.ReadFile(ruta)
	if err != nil {
		t.Fatal(err)
	}
	if err := yaml.Unmarshal(datos, destino); err != nil {
		t.Fatal(err)
	}
}

// Cada conflicto de A5, 5.4 y cada campo mal escrito impide arrancar, con un
// mensaje que dice qué pasó.
func TestMapeosInvalidosNoArrancan(t *testing.T) {
	casos := map[string]string{
		"origen-repetido":    "aparece más de una vez",
		"par-repetido":       "salen de holding:0 y de holding:4",
		"unidad-distinta":    "tiene unidad °C en f-1.yaml (origen holding:0) y K en f-2.yaml",
		"fuente-repetida":    "ya está definida en f-1.yaml",
		"sin-factor":         "falta el factor",
		"sin-desplazamiento": "falta el desplazamiento",
		"factor-cero":        "distinto de cero",
		"factor-infinito":    "distinto de cero",
		"desplazamiento-nan": "tiene que ser finito",
		"campo-desconocido":  "desplazamieto",
		"nombre-invalido":    `activo "equipo:1"`,
		"unidad-con-espacio": `unidad "N m"`,
		"sin-unidad":         "falta la unidad",
		"sin-entradas":       "no tiene entradas",
	}
	for caso, fragmento := range casos {
		t.Run(caso, func(t *testing.T) {
			_, err := cargarMapeos(filepath.Join("testdata", "invalidos", caso))
			if err == nil {
				t.Fatal("se esperaba un error")
			}
			if !strings.Contains(err.Error(), fragmento) {
				t.Fatalf("el error %q no contiene %q", err, fragmento)
			}
		})
	}
}

func TestDirectorioSinMapeos(t *testing.T) {
	if _, err := cargarMapeos(t.TempDir()); err == nil {
		t.Fatal("un directorio sin archivos .yaml no debería aceptarse")
	}
}

func TestArchivoVacioODosDocumentos(t *testing.T) {
	for nombre, contenido := range map[string]string{
		"vacio":          "",
		"dos-documentos": "fuente: f-1\nentradas:\n  - {origen: a, activo: x, variable: y, unidad: \"1\", factor: 1, desplazamiento: 0}\n---\nfuente: f-2\n",
	} {
		t.Run(nombre, func(t *testing.T) {
			dir := t.TempDir()
			if err := os.WriteFile(filepath.Join(dir, "f.yaml"), []byte(contenido), 0o644); err != nil {
				t.Fatal(err)
			}
			if _, err := cargarMapeos(dir); err == nil {
				t.Fatal("se esperaba un error")
			}
		})
	}
}
