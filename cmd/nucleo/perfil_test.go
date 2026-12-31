package main

import (
	"io"
	"net/http"
	"testing"
)

func TestElPerfilEstaApagadoPorDefecto(t *testing.T) {
	if l, err := escucharPerfil(""); l != nil || err != nil {
		t.Fatalf("%v %v", l, err)
	}
}

func TestElPerfilSoloEscuchaEnElContenedor(t *testing.T) {
	for _, d := range []string{":6060", "0.0.0.0:6060", "[::]:6060", "172.18.0.4:6060", "nucleo:6060", "localhost:6060", "127.0.0.1"} {
		if l, err := escucharPerfil(d); err == nil {
			l.Close()
			t.Errorf("se aceptó %q", d)
		}
	}
}

func TestElPerfilResponde(t *testing.T) {
	l, err := escucharPerfil("127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer l.Close()
	go servirPerfil(l)
	resp, err := http.Get("http://" + l.Addr().String() + "/debug/pprof/profile?seconds=1")
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	b, _ := io.ReadAll(resp.Body)
	// Un perfil es un archivo gzip.
	if resp.StatusCode != http.StatusOK || len(b) < 2 || b[0] != 0x1f || b[1] != 0x8b {
		t.Fatalf("%d, %d bytes", resp.StatusCode, len(b))
	}
}

// Importar net/http/pprof registra sus rutas en el mux por defecto. El núcleo
// usa el suyo, así que en el puerto de las lecturas no existen.
func TestElPerfilNoEstaEnElPuertoDeLasLecturas(t *testing.T) {
	mux := rutas(&servidor{c: &contadores{}}, func() bool { return true })
	r, _ := http.NewRequest("GET", "/debug/pprof/profile", nil)
	if _, patron := mux.Handler(r); patron != "" {
		t.Fatalf("lo atiende %q", patron)
	}
}
