// Receptor de prueba de docs/v2/004. No es parte del middleware.
//
// Ocupa el lugar del núcleo para comprobar el generador de carga: lee cada
// lectura entera, espera DEMORA y contesta 204, sin guardar nada. Así se ve
// hasta qué carga llega el generador en esta PC cuando el que recibe no lo
// frena.
//
// Configuración por variable de entorno:
//
//	DEMORA  cuánto tarda en contestar, por ejemplo 30ms (por defecto 0s)
package main

import (
	"io"
	"log"
	"net/http"
	"os"
	"time"

	"github.com/Mind-fever/Industrial-telemetry-data-pipeline/internal/lectura"
)

func main() {
	demora := time.Duration(0)
	if v := os.Getenv("DEMORA"); v != "" {
		var err error
		if demora, err = time.ParseDuration(v); err != nil || demora < 0 {
			log.Fatalf("DEMORA %q: tiene que ser una duración, por ejemplo 30ms", v)
		}
	}
	log.Printf("contestando 204 con %s de demora", demora)
	log.Fatal(http.ListenAndServe(":8080", rutas(demora)))
}

func rutas(demora time.Duration) *http.ServeMux {
	mux := http.NewServeMux()
	mux.HandleFunc("POST "+lectura.Ruta, func(w http.ResponseWriter, r *http.Request) {
		io.Copy(io.Discard, r.Body)
		time.Sleep(demora)
		w.WriteHeader(http.StatusNoContent)
	})
	mux.HandleFunc("GET /salud", func(http.ResponseWriter, *http.Request) {})
	return mux
}
