// Programa de prueba de docs/v2/004. No es parte del middleware.
//
// Busca por qué los perfiles de CPU del núcleo registran casi la mitad de lo
// que contó el cgroup. Gasta CPU de una forma conocida, se perfila a sí mismo
// y escribe una línea JSON con el perfil y con la CPU que contó su cgroup en el
// mismo tiempo. La comparación la hace ensayos/capacidad/perfil_tic.py.
//
// Configuración por variable de entorno:
//
//	FORMA     "seguido" gasta CPU sin parar; "ratos", de a ratos de menos de 1 ms
//	POR_SEG   muestras por segundo que pide el perfil (por defecto 100, lo de Go)
//	SEGUNDOS  cuánto dura el perfil (por defecto 60)
package main

import (
	"bytes"
	"compress/gzip"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"math/rand/v2"
	"os"
	"regexp"
	"runtime"
	"runtime/pprof"
	"strconv"
	"strings"
	"time"
)

const (
	// Go usa 2 hilos de ejecución en el núcleo con todas las cuotas que se midieron.
	hilos = 2
	// CPU del contenedor en nanosegundos, en el cgroup v1 de Docker Desktop.
	rutaCPU    = "/sys/fs/cgroup/cpuacct/cpuacct.usage"
	rutaKernel = "/proc/config.gz"
)

type resultado struct {
	Forma       string   `json:"forma"`
	PorSegundo  int      `json:"por_segundo"`
	Segundos    float64  `json:"segundos"`
	CPUCgroupNs int64    `json:"cpu_cgroup_ns"`
	Kernel      []string `json:"kernel"` // el tic y lo que cambia cómo se cuenta
	Go          string   `json:"go"`
	Perfil      []byte   `json:"perfil"` // pprof comprimido; en JSON va en base64
}

func main() {
	forma := os.Getenv("FORMA")
	gastar, ok := formas[forma]
	if !ok {
		log.Fatalf("FORMA %q: tiene que ser seguido o ratos", forma)
	}
	porSeg, segundos := entero("POR_SEG", 100), entero("SEGUNDOS", 60)
	runtime.GOMAXPROCS(hilos)
	r, err := medir(gastar, porSeg, time.Duration(segundos)*time.Second, func() (int64, error) { return leerCPU(rutaCPU) })
	if err != nil {
		log.Fatal(err)
	}
	r.Forma, r.Go = forma, runtime.Version()
	if r.Kernel, err = opcionesDelKernel(rutaKernel); err != nil {
		log.Fatal(err)
	}
	if err := json.NewEncoder(os.Stdout).Encode(r); err != nil {
		log.Fatal(err)
	}
}

func entero(nombre string, defecto int) int {
	v := os.Getenv(nombre)
	if v == "" {
		return defecto
	}
	n, err := strconv.Atoi(v)
	if err != nil || n <= 0 {
		log.Fatalf("%s %q: tiene que ser un entero mayor que cero", nombre, v)
	}
	return n
}

// Cada forma corre en los dos hilos hasta que se cierra fin.
var formas = map[string]func(fin <-chan struct{}){
	"seguido": func(fin <-chan struct{}) {
		for !cerrado(fin) {
			ocupar(time.Millisecond)
		}
	},
	// Duraciones al azar, para que no queden alineadas con el reloj del kernel.
	"ratos": func(fin <-chan struct{}) {
		for !cerrado(fin) {
			ocupar(entre(100*time.Microsecond, 900*time.Microsecond))
			time.Sleep(entre(500*time.Microsecond, 1500*time.Microsecond))
		}
	},
}

func cerrado(fin <-chan struct{}) bool {
	select {
	case <-fin:
		return true
	default:
		return false
	}
}

func ocupar(d time.Duration) {
	for hasta := time.Now().Add(d); time.Now().Before(hasta); {
	}
}

func entre(a, b time.Duration) time.Duration { return a + rand.N(b-a) }

// medir perfila a gastar. cpu lee los nanosegundos de CPU del contenedor.
func medir(gastar func(<-chan struct{}), porSeg int, d time.Duration, cpu func() (int64, error)) (resultado, error) {
	fin := make(chan struct{})
	defer close(fin)
	for range hilos {
		go gastar(fin)
	}
	time.Sleep(d / 30) // que arranquen antes de medir

	var perfil bytes.Buffer
	if porSeg != 100 {
		// StartCPUProfile pide siempre 100. Si la frecuencia ya está puesta, Go
		// conserva esta y escribe un aviso en stderr. Lo que quedó de verdad está
		// en el perfil, y perfil_tic.py lo comprueba.
		runtime.SetCPUProfileRate(porSeg)
	}
	if err := pprof.StartCPUProfile(&perfil); err != nil {
		return resultado{}, err
	}
	// Las dos lecturas van adentro del perfil, para no contarle CPU que no vio.
	antes, err := cpu()
	inicio := time.Now()
	if err == nil {
		time.Sleep(d)
	}
	duracion := time.Since(inicio)
	despues, err2 := cpu()
	pprof.StopCPUProfile()
	if err != nil {
		return resultado{}, err
	}
	if err2 != nil {
		return resultado{}, err2
	}
	return resultado{PorSegundo: porSeg, Segundos: duracion.Seconds(), CPUCgroupNs: despues - antes, Perfil: perfil.Bytes()}, nil
}

func leerCPU(ruta string) (int64, error) {
	b, err := os.ReadFile(ruta)
	if err != nil {
		return 0, err
	}
	return strconv.ParseInt(strings.TrimSpace(string(b)), 10, 64)
}

var opciones = regexp.MustCompile(`(?m)^CONFIG_(?:HZ|NO_HZ\w*|HIGH_RES_TIMERS|POSIX_CPU_TIMERS_TASK_WORK)=\S+$`)

// opcionesDelKernel lee la configuración del kernel que está corriendo.
func opcionesDelKernel(ruta string) ([]string, error) {
	f, err := os.Open(ruta)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	z, err := gzip.NewReader(f)
	if err != nil {
		return nil, err
	}
	b, err := io.ReadAll(z)
	if err != nil {
		return nil, err
	}
	o := opciones.FindAllString(string(b), -1)
	if len(o) == 0 {
		return nil, fmt.Errorf("%s no dice los tics por segundo", ruta)
	}
	return o, nil
}
