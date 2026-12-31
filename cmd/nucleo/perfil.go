package main

import (
	"fmt"
	"net"
	"net/http"
	"net/http/pprof"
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

// servirPerfil atiende solo el perfil de CPU. El resto de pprof no hace falta.
// No lleva WriteTimeout: la respuesta tarda lo que dura el perfil.
func servirPerfil(l net.Listener) error {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /debug/pprof/profile", pprof.Profile)
	srv := &http.Server{Handler: mux, ReadHeaderTimeout: 5 * time.Second}
	return srv.Serve(l)
}
