package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestConfiguracionDeModbus01(t *testing.T) {
	cfg, err := cargarConfiguracion("../../config/adaptadores/modbus-01.yaml")
	if err != nil {
		t.Fatal(err)
	}
	inicio, cantidad := cfg.bloque()
	// Diez dispositivos de tres variables en cuatro registros: una consulta de
	// 40 registros que da 30 lecturas.
	if cfg.Fuente != "modbus-01" || cfg.Periodo != time.Second || len(cfg.Registros) != 30 ||
		inicio != 0 || cantidad != 40 {
		t.Errorf("fuente %s, período %s, %d variables, bloque desde %d de %d; quiero modbus-01, 1s, 30, 0 y 40",
			cfg.Fuente, cfg.Periodo, len(cfg.Registros), inicio, cantidad)
	}
}

// TestConfiguracionCoincideConElSimulador compara las 30 variables del archivo
// real con el mapa de registros del simulador (cmd/simulador-modbus/registros.go):
// el dispositivo i tiene int16 en 4i, uint16 en 4i+1 y uint32 en 4i+2.
func TestConfiguracionCoincideConElSimulador(t *testing.T) {
	cfg, err := cargarConfiguracion("../../config/adaptadores/modbus-01.yaml")
	if err != nil {
		t.Fatal(err)
	}
	if len(cfg.Registros) != 30 {
		t.Fatalf("%d variables, quiero 30", len(cfg.Registros))
	}
	for i := 0; i < 10; i++ {
		quiero := []registro{
			{Direccion: uint16(4 * i), Tipo: "int16"},
			{Direccion: uint16(4*i + 1), Tipo: "uint16"},
			{Direccion: uint16(4*i + 2), Tipo: "uint32"}, // palabra alta en 4i+2, baja en 4i+3
		}
		for j, q := range quiero {
			if got := cfg.Registros[3*i+j]; got != q {
				t.Errorf("dispositivo %d, variable %d: %+v, quiero %+v", i, j, got, q)
			}
		}
	}
}

func TestConfiguracionInvalidaNoArranca(t *testing.T) {
	base := "fuente: modbus-01\nservidor: tcp://equipo:5020\nperiodo: 1s\n"
	casos := map[string]string{
		"tipo desconocido":     base + "registros:\n  - {direccion: 0, tipo: float32}\n",
		"registros solapados":  base + "registros:\n  - {direccion: 0, tipo: uint32}\n  - {direccion: 1, tipo: int16}\n",
		"sin período":          "fuente: modbus-01\nservidor: tcp://equipo:5020\nregistros:\n  - {direccion: 0, tipo: int16}\n",
		"más de 125 registros": base + "registros:\n  - {direccion: 0, tipo: int16}\n  - {direccion: 200, tipo: int16}\n",
		"uint32 en la última":  base + "registros:\n  - {direccion: 65535, tipo: uint32}\n",
	}
	for nombre, contenido := range casos {
		ruta := filepath.Join(t.TempDir(), "config.yaml")
		if err := os.WriteFile(ruta, []byte(contenido), 0o600); err != nil {
			t.Fatal(err)
		}
		if _, err := cargarConfiguracion(ruta); err == nil {
			t.Errorf("%s: la configuración se aceptó", nombre)
		} else if !strings.Contains(err.Error(), ruta) {
			t.Errorf("%s: el error no dice qué archivo falló: %v", nombre, err)
		}
	}
}

func TestDecodificacionDeLosTresTipos(t *testing.T) {
	bloque := []uint16{0xFF9C, 1000, 0x0001, 0x86A0}
	casos := []struct {
		r      registro
		quiero float64
	}{
		{registro{Direccion: 0, Tipo: "int16"}, -100}, // -10,0 °C en décimas, sin escalar
		{registro{Direccion: 1, Tipo: "uint16"}, 1000},
		{registro{Direccion: 2, Tipo: "uint32"}, 100000}, // palabra alta primero
	}
	for _, c := range casos {
		got, err := decodificar(bloque, 0, c.r)
		if err != nil || got != c.quiero {
			t.Errorf("%s en %d: %v, %v; quiero %v", c.r.Tipo, c.r.Direccion, got, err, c.quiero)
		}
	}
}

func TestRegistroFueraDeLaRespuestaNoSeDecodifica(t *testing.T) {
	_, err := decodificar([]uint16{1, 2}, 0, registro{Direccion: 1, Tipo: "uint32"})
	if err == nil {
		t.Error("un uint32 que empieza en el último registro se decodificó")
	}
}
