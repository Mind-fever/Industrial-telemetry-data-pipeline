package main

import (
	"fmt"
	"net"
	"testing"
	"time"

	"github.com/simonvetter/modbus"
)

// TestServidorEntregaLosCuarentaRegistros arranca el servidor real en un puerto
// local y lo lee por TCP con un cliente Modbus, como lo hará el adaptador. En el
// instante inicial la onda vale cero, así que cada registro tiene un valor
// conocido. Con -v imprime los diez dispositivos.
func TestServidorEntregaLosCuarentaRegistros(t *testing.T) {
	url := "tcp://" + direccionLibre(t)
	sim := nuevoSimulador(inicioPrueba)
	srv, err := modbus.NewServer(&modbus.ServerConfiguration{URL: url, Timeout: 5 * time.Second, MaxClients: 1}, sim)
	if err != nil {
		t.Fatal(err)
	}
	if err := srv.Start(); err != nil {
		t.Fatal(err)
	}
	defer srv.Stop()

	cliente, err := modbus.NewClient(&modbus.ClientConfiguration{URL: url, Timeout: 2 * time.Second})
	if err != nil {
		t.Fatal(err)
	}
	if err := cliente.Open(); err != nil {
		t.Fatal(err)
	}
	defer cliente.Close()

	// Una sola consulta de 40 registros, la misma que hará el adaptador.
	regs, err := cliente.ReadRegisters(0, totalRegistros, modbus.HOLDING_REGISTER)
	if err != nil {
		t.Fatalf("lectura de los %d registros: %v", totalRegistros, err)
	}
	if len(regs) != totalRegistros {
		t.Fatalf("llegaron %d registros, quiero %d", len(regs), totalRegistros)
	}

	t.Logf("%-12s %-22s %-10s %s", "dispositivo", "temperatura (registro)", "velocidad", "energía (alta, baja)")
	for i := 0; i < dispositivos; i++ {
		b := i * registrosPorDispositivo
		temperatura := int16(regs[b])
		quieroTemp := int16(-100 + 100*i) // -10,0 °C a 80,0 °C, en décimas
		quieroVel := uint16(1000 + 100*i)
		quieroEnergia := uint32(100000 * (i + 1))
		energia := uint32(regs[b+2])<<16 | uint32(regs[b+3])

		t.Logf("%-12d %5.1f °C (%#04x)      %-10d %d (%#04x, %#04x)",
			i, float64(temperatura)/10, regs[b], regs[b+1], energia, regs[b+2], regs[b+3])

		if temperatura != quieroTemp {
			t.Errorf("dispositivo %d: temperatura %d décimas, quiero %d", i, temperatura, quieroTemp)
		}
		if regs[b+1] != quieroVel {
			t.Errorf("dispositivo %d: velocidad %d, quiero %d", i, regs[b+1], quieroVel)
		}
		if energia != quieroEnergia {
			t.Errorf("dispositivo %d: energía %d, quiero %d", i, energia, quieroEnergia)
		}
	}

	// Detecta una inversión del orden de las palabras: la energía del
	// dispositivo 0 es 100000 = 0x000186A0, con palabras distintas. El cliente
	// la lee con palabra alta primero, que es el orden del simulador; si el
	// simulador las invirtiera, el valor leído sería 0x86A00001 = 2258632705.
	if err := cliente.SetEncoding(modbus.BIG_ENDIAN, modbus.HIGH_WORD_FIRST); err != nil {
		t.Fatal(err)
	}
	energia, err := cliente.ReadUint32(2, modbus.HOLDING_REGISTER)
	if err != nil {
		t.Fatalf("lectura de 32 bits: %v", err)
	}
	if energia != 100000 {
		t.Errorf("energía leída como 32 bits = %d, quiero 100000 (¿palabras invertidas?)", energia)
	}

	// Pedir más allá del registro 39 es un error Modbus, no una respuesta vacía.
	if _, err := cliente.ReadRegisters(38, 3, modbus.HOLDING_REGISTER); err == nil {
		t.Error("leer los registros 38 a 40 no dio error")
	}
}

// direccionLibre pide al sistema un puerto TCP libre en la interfaz local.
func direccionLibre(t *testing.T) string {
	t.Helper()
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer l.Close()
	return fmt.Sprintf("127.0.0.1:%d", l.Addr().(*net.TCPAddr).Port)
}
