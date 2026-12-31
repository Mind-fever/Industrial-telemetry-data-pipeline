package main

import (
	"testing"
	"time"
)

func TestEsperaLote(t *testing.T) {
	for texto, want := range map[string]time.Duration{
		"1ms": time.Millisecond, "20ms": 20 * time.Millisecond, esperaLote.String(): 100 * time.Millisecond, "1s": time.Second,
	} {
		if got, err := leerEsperaLote(texto); err != nil || got != want {
			t.Errorf("%q: %v, %v", texto, got, err)
		}
	}
	// "20" no tiene unidad, y con 0 el pedido de lote falla siempre.
	for _, texto := range []string{"20", "0", "-20ms", "999us", "2s", "rápido", ""} {
		if got, err := leerEsperaLote(texto); err == nil {
			t.Errorf("%q se aceptó como %v", texto, got)
		}
	}
}
