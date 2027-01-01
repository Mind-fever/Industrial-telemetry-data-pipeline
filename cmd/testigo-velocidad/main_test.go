package main

import (
	"os"
	"path/filepath"
	"testing"
	"time"
)

func TestMedidasHaceTodas(t *testing.T) {
	if us := medidas(3); len(us) != 3 {
		t.Fatalf("hizo %d medidas", len(us))
	}
}

// Con 5 por segundo, 10 ms serían el 5 % de un núcleo: ya no sería un testigo.
// Se cronometran muchas juntas porque el reloj de Windows no llega a ver una.
func TestCadaCuentaEsCorta(t *testing.T) {
	inicio := time.Now()
	for range 50 {
		cuenta(1, vueltas)
	}
	if una := time.Since(inicio) / 50; una < 200*time.Microsecond || una > 10*time.Millisecond {
		t.Errorf("cada cuenta tarda %v: tiene que ser cerca de 1 ms", una)
	}
}

func TestLeeLosArchivosDelSistema(t *testing.T) {
	a := filepath.Join(t.TempDir(), "x")
	if err := os.WriteFile(a, []byte("77301.72 900000.10\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if u, err := leerUptime(a); err != nil || u != 77301.72 {
		t.Errorf("uptime %v, %v", u, err)
	}
	if err := os.WriteFile(a, []byte("12345\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if n, err := leerEntero(a); err != nil || n != 12345 {
		t.Errorf("entero %v, %v", n, err)
	}
	if _, err := leerUptime(a + "-no-existe"); err == nil {
		t.Error("un archivo que falta tiene que dar error")
	}
}
