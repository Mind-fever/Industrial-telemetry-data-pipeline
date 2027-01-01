package main

import (
	"fmt"
	"net"
	"net/http"
	"net/http/pprof"
	"runtime"
	"strconv"
	"sync"
	"time"
)

// escucharPerfil abre el perfil de CPU (docs/v2/004) en un servidor aparte. Con
// la dirección vacía, que es lo normal, no abre nada y devuelve nil.
//
// Solo acepta 127.0.0.1: el perfil muestra el interior del proceso y prenderlo
// gasta CPU, así que nadie de afuera del contenedor tiene que poder pedirlo. Va
// en su propio puerto para que tampoco aparezca en el de las lecturas.
func escucharPerfil(direccion string) (net.Listener, error) {
	if direccion == "" {
		return nil, nil
	}
	host, _, err := net.SplitHostPort(direccion)
	if err != nil {
		return nil, err
	}
	if host != "127.0.0.1" {
		return nil, fmt.Errorf("%q no se acepta: el perfil solo escucha en 127.0.0.1", direccion)
	}
	return net.Listen("tcp4", direccion)
}

// frecuenciaPerfil lee cuántas muestras por segundo se piden. Vacío devuelve 0:
// queda la de Go, 100.
func frecuenciaPerfil(v string) (int, error) {
	if v == "" {
		return 0, nil
	}
	n, err := strconv.Atoi(v)
	if err != nil || n < 1 || n > 100 {
		return 0, fmt.Errorf("%q: tiene que ser un entero de 1 a 100", v)
	}
	return n, nil
}

// servirPerfil atiende solo el perfil de CPU. El resto de pprof no hace falta.
// No lleva WriteTimeout: la respuesta tarda lo que dura el perfil.
func servirPerfil(l net.Listener, porSegundo int) error {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /debug/pprof/profile", perfilar(porSegundo))
	srv := &http.Server{Handler: mux, ReadHeaderTimeout: 5 * time.Second}
	return srv.Serve(l)
}

// perfilar devuelve el perfil de Go. Con otra frecuencia, la fija antes: pprof
// pide siempre 100, pero Go conserva la que ya está puesta y escribe un aviso
// en stderr. El perfil guarda la que usó, y el ensayo la comprueba.
func perfilar(porSegundo int) http.HandlerFunc {
	if porSegundo == 0 {
		return pprof.Profile
	}
	var uno sync.Mutex
	return func(w http.ResponseWriter, r *http.Request) {
		// De a uno: un segundo pedido no puede cambiarle la frecuencia al primero.
		if !uno.TryLock() {
			http.Error(w, "ya hay un perfil en curso", http.StatusConflict)
			return
		}
		defer uno.Unlock()
		runtime.SetCPUProfileRate(porSegundo)
		defer runtime.SetCPUProfileRate(0) // si pprof no llegó a empezar, que no quede prendido
		pprof.Profile(w, r)
	}
}
