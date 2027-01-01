package main

import (
	"errors"
	"fmt"
	"math"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgconn"
)

// La hora original llega a la sentencia como entero, sin perder nanosegundos,
// también en los extremos del rango.
func TestSentenciaConservaLosNanosegundos(t *testing.T) {
	var ps []pendiente
	for _, ts := range []int64{1794830400250000001, 1794830400250000002, math.MaxInt64 - 1} {
		p, err := pendienteDeEvento([]byte(fmt.Sprintf(
			`{"fuente":"modbus-01","activo":"equipo-1","variable":"temperatura","unidad":"°C","valor":-11.8,"timestamp":%d}`, ts)))
		if err != nil {
			t.Fatal(err)
		}
		ps = append(ps, p)
	}
	sql, args, err := sentencia(ps)
	if err != nil || sql != insertarMediciones {
		t.Fatalf("sentencia inesperada (error %v): %s", err, sql)
	}
	ts := args[0].([]int64)
	if ts[0] != 1794830400250000001 || ts[1] != 1794830400250000002 || ts[2] != math.MaxInt64-1 {
		t.Fatalf("horas cambiadas: %v", ts)
	}
	if v := args[5].([]float64); v[0] != -11.8 {
		t.Fatalf("valor cambiado: %v", v)
	}
	if u := args[4].([]string); u[0] != "°C" {
		t.Fatalf("unidad cambiada: %v", u)
	}
}

func TestSentenciaDeMetricas(t *testing.T) {
	p, err := pendienteDeMuestra([]byte(`{"medicion":"nats","etiquetas":{"stream":"telemetria"},"enteros":{"bytes":9007199254740993},"reales":{"cpu":1.5},"timestamp":7}`))
	if err != nil {
		t.Fatal(err)
	}
	sql, args, err := sentencia([]pendiente{p})
	if err != nil || sql != insertarMetricas {
		t.Fatalf("sentencia inesperada (error %v)", err)
	}
	if got, want := args[3].([]string)[0], `{"bytes":9007199254740993,"cpu":1.5}`; got != want {
		t.Fatalf("campos %s, se esperaba %s", got, want)
	}
}

// El código de PostgreSQL decide si se aísla el lote o se devuelve entero.
func TestClasesDeErrorDePostgres(t *testing.T) {
	casos := map[string]clase{
		"22021": rechazoParcial,  // carácter inválido en un texto
		"23514": rechazoParcial,  // restricción check
		"42P01": rechazoGenerico, // falta la tabla
		"42501": rechazoGenerico, // falta el permiso
		"57P03": falloComun,      // la base está arrancando
		"53100": falloComun,      // disco lleno
	}
	for codigo, want := range casos {
		if got := clasificar(&errPostgres{&pgconn.PgError{Code: codigo}}); got != want {
			t.Errorf("%s: clase %v, se esperaba %v", codigo, got, want)
		}
	}
	if got := clasificar(errors.New("conexión rechazada")); got != falloComun {
		t.Errorf("un error de red es un fallo común, no %v", got)
	}
}

// Con la base caída el lote queda para reentrega y la persistencia no se detiene.
func TestTimescaleCaidaDevuelveElLote(t *testing.T) {
	w, err := nuevoEscritorTimescale("postgres://x:y@127.0.0.1:1/z", 500*time.Millisecond)
	if err != nil {
		t.Fatal(err)
	}
	p := nuevoProcesador("http://sin-uso")
	p.w = w
	ms := lote(&atomic.Int64{}, evt("equipo-1", `"valor":1,"timestamp":1`), evt("equipo-2", `"valor":2,"timestamp":2`))
	p.procesar(comoMsgs(ms), time.Now())
	comparar(t, decisiones(ms), "nak", "nak")
	if p.c.escriturasFallidas.Load() != 1 || p.c.escritos.Load() != 0 {
		t.Fatalf("contadores: %v", p.c.enteros())
	}
}

func TestLaClaveNoApareceEnElError(t *testing.T) {
	for _, url := range []string{"", "postgres://u:secreta@host:noespuerto/db"} {
		_, err := nuevoEscritorTimescale(url, time.Second)
		if err == nil || strings.Contains(err.Error(), "secreta") {
			t.Errorf("%q: error %v", url, err)
		}
	}
}
