package main

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/simonvetter/modbus"

	"github.com/Mind-fever/Industrial-telemetry-data-pipeline/internal/envio"
	"github.com/Mind-fever/Industrial-telemetry-data-pipeline/internal/lectura"
)

// equipoDePrueba es un servidor Modbus mínimo con el registro de retención 0 en
// 235, el dato crudo del ejemplo de A5, 5.6.
type equipoDePrueba struct{}

func (equipoDePrueba) HandleHoldingRegisters(req *modbus.HoldingRegistersRequest) ([]uint16, error) {
	if req.IsWrite || req.Addr != 0 || req.Quantity != 1 {
		return nil, modbus.ErrIllegalDataAddress
	}
	return []uint16{235}, nil
}
func (equipoDePrueba) HandleCoils(*modbus.CoilsRequest) ([]bool, error) {
	return nil, modbus.ErrIllegalFunction
}
func (equipoDePrueba) HandleDiscreteInputs(*modbus.DiscreteInputsRequest) ([]bool, error) {
	return nil, modbus.ErrIllegalFunction
}
func (equipoDePrueba) HandleInputRegisters(*modbus.InputRegistersRequest) ([]uint16, error) {
	return nil, modbus.ErrIllegalFunction
}

// TestLecturaDelEjemploDeA5 recorre el camino completo del adaptador sin
// núcleo: consulta por TCP un equipo Modbus real y envía la lectura a un
// receptor HTTP que solo existe en esta prueba. Con -v imprime el JSON recibido.
func TestLecturaDelEjemploDeA5(t *testing.T) {
	url := "tcp://" + direccionLibre(t)
	srv, err := modbus.NewServer(&modbus.ServerConfiguration{URL: url, Timeout: 5 * time.Second, MaxClients: 1}, equipoDePrueba{})
	if err != nil {
		t.Fatal(err)
	}
	if err := srv.Start(); err != nil {
		t.Fatal(err)
	}
	defer srv.Stop()

	recibido := make(chan []byte, 1)
	receptor := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		cuerpo, _ := io.ReadAll(r.Body)
		recibido <- cuerpo
		w.WriteHeader(http.StatusNoContent)
	}))
	defer receptor.Close()

	cfg := configuracion{
		Fuente: "modbus-01", Servidor: url, Periodo: time.Second,
		Registros: []registro{{Direccion: 0, Tipo: "int16"}},
	}
	cliente, err := modbus.NewClient(&modbus.ClientConfiguration{URL: url, Timeout: time.Second})
	if err != nil {
		t.Fatal(err)
	}
	c := &envio.Contadores{}
	a := &adaptador{cfg: cfg, cliente: cliente, c: c,
		enviador: envio.Nuevo(receptor.URL, 10, time.Second, 10*time.Millisecond, c)}
	defer cliente.Close()

	antes := time.Now().UnixNano()
	a.consultar()
	despues := time.Now().UnixNano()

	ctx, cancelar := context.WithCancel(context.Background())
	defer cancelar()
	go a.enviador.Ejecutar(ctx)

	var cuerpo []byte
	select {
	case cuerpo = <-recibido:
	case <-time.After(3 * time.Second):
		t.Fatal("el receptor no recibió ninguna lectura")
	}
	t.Logf("el núcleo recibiría: %s", cuerpo)

	var l lectura.Lectura
	if err := json.Unmarshal(cuerpo, &l); err != nil {
		t.Fatal(err)
	}
	if l.Fuente != "modbus-01" || l.Origen != "holding:0" || l.Valor != 235 {
		t.Errorf("lectura %+v; quiero fuente modbus-01, origen holding:0, valor 235", l)
	}
	if l.Timestamp < antes || l.Timestamp > despues {
		t.Errorf("timestamp %d fuera de la consulta [%d, %d]", l.Timestamp, antes, despues)
	}
	if a.leidas.Load() != 1 || a.consultasFallidas.Load() != 0 {
		t.Errorf("leídas %d, consultas fallidas %d; quiero 1 y 0", a.leidas.Load(), a.consultasFallidas.Load())
	}
}

func TestConsultaFallidaNoGeneraLecturas(t *testing.T) {
	url := "tcp://" + direccionLibre(t) // nadie escucha ahí
	cliente, err := modbus.NewClient(&modbus.ClientConfiguration{URL: url, Timeout: 200 * time.Millisecond})
	if err != nil {
		t.Fatal(err)
	}
	c := &envio.Contadores{}
	a := &adaptador{
		cfg:      configuracion{Fuente: "modbus-01", Registros: []registro{{Direccion: 0, Tipo: "int16"}}},
		cliente:  cliente,
		c:        c,
		enviador: envio.Nuevo("http://no-se-usa", 10, time.Second, time.Second, c),
	}

	a.consultar()
	a.consultar()

	if a.consultasFallidas.Load() != 2 || a.leidas.Load() != 0 || a.enviador.Pendientes() != 0 {
		t.Errorf("fallidas %d, leídas %d, pendientes %d; quiero 2, 0 y 0",
			a.consultasFallidas.Load(), a.leidas.Load(), a.enviador.Pendientes())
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
