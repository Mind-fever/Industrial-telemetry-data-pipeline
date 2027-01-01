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

func TestMedirDevuelveLaDiferenciaDelCgroup(t *testing.T) {
	lecturas := []int64{1_000, 51_000}
	r, err := medir(formas["ratos"], 20, 300*time.Millisecond, func() (int64, error) {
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
	if _, err := medir(formas["seguido"], 100, 30*time.Millisecond, func() (int64, error) { return 0, falla }); !errors.Is(err, falla) {
		t.Errorf("error %v, se esperaba %v", err, falla)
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
