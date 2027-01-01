package main

import (
	"compress/gzip"
	"encoding/binary"
	"io"
	"net/http"
	"net/http/httptest"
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
	go servirPerfil(l, 0)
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

func TestFrecuenciaDelPerfil(t *testing.T) {
	if n, err := frecuenciaPerfil(""); n != 0 || err != nil {
		t.Errorf("vacía: %d, %v", n, err)
	}
	if n, err := frecuenciaPerfil("20"); n != 20 || err != nil {
		t.Errorf("20: %d, %v", n, err)
	}
	for _, v := range []string{"0", "-1", "101", "20hz"} {
		if _, err := frecuenciaPerfil(v); err == nil {
			t.Errorf("se aceptó %q", v)
		}
	}
}

// El perfil dice cada cuántos nanosegundos muestreó. Sin la variable tiene que
// seguir siendo la de Go; con ella, la pedida, y solo en ese perfil.
func TestElPerfilMuestreaComoSePide(t *testing.T) {
	for _, c := range []struct {
		porSegundo int
		periodo    uint64
	}{{0, 10_000_000}, {20, 50_000_000}, {0, 10_000_000}} {
		w := httptest.NewRecorder()
		perfilar(c.porSegundo)(w, httptest.NewRequest("GET", "/debug/pprof/profile?seconds=1", nil))
		z, err := gzip.NewReader(w.Body)
		if err != nil {
			t.Fatal(err)
		}
		b, err := io.ReadAll(z)
		if err != nil {
			t.Fatal(err)
		}
		if p := periodo(b); p != c.periodo {
			t.Errorf("con %d: cada %d ns, se esperaba %d", c.porSegundo, p, c.periodo)
		}
	}
}

// periodo lee el campo 12 (period) del mensaje Profile, que es protobuf.
func periodo(b []byte) uint64 {
	for len(b) > 0 {
		clave, n := binary.Uvarint(b)
		b = b[n:]
		v, n := binary.Uvarint(b)
		b = b[n:]
		if clave>>3 == 12 {
			return v
		}
		if clave&7 == 2 { // el valor es un largo: se saltea el contenido
			b = b[v:]
		}
	}
	return 0
}

// Dos pedidos juntos: uno hace el perfil y el otro se rechaza, sea cual sea el
// que llegue primero.
func TestUnSoloPerfilALaVez(t *testing.T) {
	h := perfilar(20)
	codigos := make(chan int, 2)
	for range 2 {
		go func() {
			w := httptest.NewRecorder()
			h(w, httptest.NewRequest("GET", "/debug/pprof/profile?seconds=1", nil))
			codigos <- w.Code
		}()
	}
	if a, b := <-codigos, <-codigos; a != http.StatusConflict || b != http.StatusOK {
		t.Errorf("respondieron %d y %d, se esperaba 409 enseguida y 200 al terminar", a, b)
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
