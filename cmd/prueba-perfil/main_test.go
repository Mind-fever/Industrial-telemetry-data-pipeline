package main

import (
	"compress/gzip"
	"errors"
	"os"
	"path/filepath"
	"slices"
	"testing"
	"time"
)

func ratos(fin <-chan struct{}) { formas["ratos"].gastar(1_000, fin) }

func TestMedirDevuelveLaDiferenciaDelCgroup(t *testing.T) {
	lecturas := []int64{1_000, 51_000}
	r, err := medir(ratos, 4, 20, 300*time.Millisecond, func() (int64, error) {
		x := lecturas[0]
		lecturas = lecturas[1:]
		return x, nil
	})
	if err != nil {
		t.Fatal(err)
	}
	if r.CPUCgroupNs != 50_000 || r.PorSegundo != 20 || r.Segundos < 0.3 {
		t.Errorf("resultado inesperado: %d ns, %d por segundo, %.2f s", r.CPUCgroupNs, r.PorSegundo, r.Segundos)
	}
	if len(r.Perfil) < 2 || r.Perfil[0] != 0x1f || r.Perfil[1] != 0x8b {
		t.Error("el perfil no está comprimido con gzip")
	}
}

func TestMedirAvisaSiNoPuedeLeerElCgroup(t *testing.T) {
	falla := errors.New("no está")
	if _, err := medir(ratos, 4, 100, 30*time.Millisecond, func() (int64, error) { return 0, falla }); !errors.Is(err, falla) {
		t.Errorf("error %v, se esperaba %v", err, falla)
	}
}

// El reparto de la CPU es el de las vueltas solo si cada vuelta cuesta lo mismo
// en las tres. Se comprueba que hagan la misma cuenta y no cuánto tardan: con
// núcleos rápidos y lentos, el tiempo cambia más que lo que se busca. Lo que
// cuestan de verdad lo mira el control de la prueba corta, sin parar a 100.
func TestLasTresFuncionesHacenLoMismo(t *testing.T) {
	for _, n := range []int{0, 1, 1000} {
		if a, b, c := trabajoA(7, n), trabajoB(7, n), trabajoC(7, n); a != b || b != c {
			t.Errorf("con %d vueltas: %d, %d y %d", n, a, b, c)
		}
	}
}

func TestCadaFormaCuentaSuReparto(t *testing.T) {
	porMs := vueltasPorMs()
	for nombre, f := range formas {
		r, err := medir(func(fin <-chan struct{}) { f.gastar(porMs, fin) }, f.goroutines, 0, 500*time.Millisecond, func() (int64, error) { return 0, nil })
		if err != nil {
			t.Fatal(err)
		}
		if nombre == "fases" {
			// Con la PC ocupada, una pausa ajena también la hace volver a empezar: el
			// reparto cambia, y por eso se cuenta. Acá alcanza con que pase por las tres.
			if slices.Contains(r.Vueltas[:], 0) {
				t.Errorf("fases: %v", r.Vueltas)
			}
			continue
		}
		suma := float64(r.Vueltas[0] + r.Vueltas[1] + r.Vueltas[2])
		for i, debe := range []float64{0.7, 0.2, 0.1} {
			if parte := float64(r.Vueltas[i]) / suma; parte < debe-0.06 || parte > debe+0.06 {
				t.Errorf("%s: la función %d hizo %.2f, se esperaba cerca de %.1f", nombre, i, parte, debe)
			}
		}
	}
}

func TestSinPerfilPropio(t *testing.T) {
	r, err := medir(ratos, 4, 0, 30*time.Millisecond, func() (int64, error) { return 7, nil })
	if err != nil || len(r.Perfil) != 0 {
		t.Errorf("%d bytes, %v", len(r.Perfil), err)
	}
}

func TestLeerCPU(t *testing.T) {
	ruta := filepath.Join(t.TempDir(), "uso")
	if err := os.WriteFile(ruta, []byte("123456789\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if n, err := leerCPU(ruta); err != nil || n != 123456789 {
		t.Errorf("%d, %v", n, err)
	}
}

func TestOpcionesDelKernel(t *testing.T) {
	escribir := func(texto string) string {
		ruta := filepath.Join(t.TempDir(), "config.gz")
		f, err := os.Create(ruta)
		if err != nil {
			t.Fatal(err)
		}
		defer f.Close()
		z := gzip.NewWriter(f)
		z.Write([]byte(texto))
		z.Close()
		return ruta
	}
	o, err := opcionesDelKernel(escribir("# CONFIG_HZ_250 is not set\nCONFIG_HZ_100=y\nCONFIG_HZ=100\nCONFIG_NO_HZ_IDLE=y\n"))
	if err != nil || !slices.Equal(o, []string{"CONFIG_HZ=100", "CONFIG_NO_HZ_IDLE=y"}) {
		t.Errorf("%v, %v", o, err)
	}
	if _, err := opcionesDelKernel(escribir("CONFIG_X=y\n")); err == nil {
		t.Error("sin CONFIG_HZ tenía que dar error")
	}
}

func TestLeerUptime(t *testing.T) {
	a := filepath.Join(t.TempDir(), "uptime")
	if err := os.WriteFile(a, []byte("77301.72 900000.10\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if u, err := leerUptime(a); err != nil || u != 77301.72 {
		t.Errorf("uptime %v, %v", u, err)
	}
}
