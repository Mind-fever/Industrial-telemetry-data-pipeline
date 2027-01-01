// Testigo de velocidad de docs/v2/005. No es parte del middleware.
//
// Dice si la máquina anduvo más lenta en un momento que en otro. Hace siempre la
// misma cuenta, de alrededor de 1 ms, cinco veces por segundo, y anota cuánto
// tardó. Si tarda más, la máquina le dio menos: bajó la frecuencia, lo puso en
// un núcleo lento o lo hizo esperar. Gasta cerca del 0,5 % de un núcleo y anota
// también cuánto gastó, para comprobarlo.
//
// Mide cuentas, no memoria ni disco. Y corre en el núcleo que le toque, que
// puede no ser el de NATS: por eso se usa la mediana de muchas medidas.
package main

import (
	"encoding/json"
	"log"
	"os"
	"runtime"
	"strconv"
	"strings"
	"time"
)

const (
	vueltas  = 1_200_000
	cada     = 200 * time.Millisecond
	porLinea = 5
	// CPU del contenedor en nanosegundos, en el cgroup v1 de Docker Desktop.
	rutaCPU = "/sys/fs/cgroup/cpuacct/cpuacct.usage"
	// El mismo reloj que anotan el lector de cgroups y perf.
	rutaUptime = "/proc/uptime"
)

type linea struct {
	Uptime float64 `json:"uptime"` // segundos desde que arrancó la máquina virtual, al terminar la última medida
	Us     []int64 `json:"us"`     // lo que tardó cada medida
	CPUNs  int64   `json:"cpu_ns"` // lo que lleva gastado el testigo
}

func main() {
	runtime.GOMAXPROCS(1)
	salida := json.NewEncoder(os.Stdout)
	for range time.Tick(porLinea * cada) {
		l := linea{Us: medidas(porLinea)}
		var err error
		if l.Uptime, err = leerUptime(rutaUptime); err != nil {
			log.Fatal(err)
		}
		if l.CPUNs, err = leerEntero(rutaCPU); err != nil {
			log.Fatal(err)
		}
		if err := salida.Encode(l); err != nil {
			log.Fatal(err)
		}
	}
}

// medidas hace n veces la misma cuenta, separadas entre sí, y devuelve los
// microsegundos de cada una.
func medidas(n int) []int64 {
	us := make([]int64, n)
	for i := range us {
		if i > 0 {
			time.Sleep(cada)
		}
		inicio := time.Now()
		runtime.KeepAlive(cuenta(uint64(i), vueltas))
		us[i] = time.Since(inicio).Microseconds()
	}
	return us
}

//go:noinline
func cuenta(x uint64, n int) uint64 {
	for range n {
		x = x*6364136223846793005 + 1442695040888963407
	}
	return x
}

func leerUptime(ruta string) (float64, error) {
	b, err := os.ReadFile(ruta)
	if err != nil {
		return 0, err
	}
	primero, _, _ := strings.Cut(string(b), " ")
	return strconv.ParseFloat(primero, 64)
}

func leerEntero(ruta string) (int64, error) {
	b, err := os.ReadFile(ruta)
	if err != nil {
		return 0, err
	}
	return strconv.ParseInt(strings.TrimSpace(string(b)), 10, 64)
}
