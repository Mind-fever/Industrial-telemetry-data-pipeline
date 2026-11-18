package main

import (
	"errors"
	"testing"
	"time"

	"github.com/simonvetter/modbus"
)

var inicioPrueba = time.Date(2026, 11, 16, 12, 0, 0, 0, time.UTC)

func TestTemperaturaNegativaEnComplementoADos(t *testing.T) {
	casos := []struct {
		celsius float64
		quiero  uint16
	}{
		{23.5, 235},
		{0, 0},
		{-5.0, 0xFFCE},  // -50 décimas
		{-10.0, 0xFF9C}, // -100 décimas
	}
	for _, c := range casos {
		if got := temperaturaARegistro(c.celsius); got != c.quiero {
			t.Errorf("temperaturaARegistro(%v) = %#04x, quiero %#04x", c.celsius, got, c.quiero)
		}
	}
}

func TestEnergiaVaPalabraAltaPrimero(t *testing.T) {
	alta, baja := palabrasUint32(100000) // 0x000186A0
	if alta != 0x0001 || baja != 0x86A0 {
		t.Errorf("palabrasUint32(100000) = %#04x, %#04x; quiero 0x0001, 0x86a0", alta, baja)
	}
}

func TestEnergiaNuncaBaja(t *testing.T) {
	s := nuevoSimulador(inicioPrueba)
	anterior := energiaDe(s, 0)
	for seg := 1; seg <= 600; seg++ {
		s.actualizar(inicioPrueba.Add(time.Duration(seg) * time.Second))
		actual := energiaDe(s, 0)
		if actual < anterior {
			t.Fatalf("a los %d s la energía bajó de %d a %d", seg, anterior, actual)
		}
		anterior = actual
	}
}

func TestTemperaturaOscilaAlrededorDeLaBase(t *testing.T) {
	s := nuevoSimulador(inicioPrueba)
	// Un cuarto de período después, la onda está en su máximo: base + 2 °C.
	s.actualizar(inicioPrueba.Add(periodoOnda / 4))
	// Dispositivo 3: base 20 °C, así que 22,0 °C, que son 220 décimas.
	if got := s.registros[3*registrosPorDispositivo]; got != 220 {
		t.Errorf("temperatura del dispositivo 3 en el máximo = %d, quiero 220", got)
	}
}

func TestLecturaFueraDeRangoDevuelveDireccionIlegal(t *testing.T) {
	s := nuevoSimulador(inicioPrueba)
	_, err := s.HandleHoldingRegisters(&modbus.HoldingRegistersRequest{Addr: 38, Quantity: 3})
	if !errors.Is(err, modbus.ErrIllegalDataAddress) {
		t.Errorf("leer los registros 38 a 40 dio %v, quiero ErrIllegalDataAddress", err)
	}
}

func TestEscrituraSeRechaza(t *testing.T) {
	s := nuevoSimulador(inicioPrueba)
	_, err := s.HandleHoldingRegisters(&modbus.HoldingRegistersRequest{
		Addr: 0, Quantity: 1, IsWrite: true, Args: []uint16{1},
	})
	if !errors.Is(err, modbus.ErrIllegalFunction) {
		t.Errorf("escribir dio %v, quiero ErrIllegalFunction", err)
	}
}

// energiaDe une las dos palabras de la energía del dispositivo i.
func energiaDe(s *simulador, i int) uint32 {
	base := i * registrosPorDispositivo
	return uint32(s.registros[base+2])<<16 | uint32(s.registros[base+3])
}
