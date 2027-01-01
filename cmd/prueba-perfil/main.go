// Programa de prueba de docs/v2/004. No es parte del middleware.
//
// Sirve para saber cuándo se le puede creer a un perfil de CPU. Gasta CPU de una
// forma conocida y la reparte entre tres funciones, contando cuántas vueltas
// hace cada una: cerca de 70, 20 y 10 %. Se perfila a sí mismo y escribe una línea JSON con el perfil y con la
// CPU que contó su cgroup en el mismo tiempo. Un perfil sirve si registró casi
// toda la CPU y si encontró ese reparto. Lo evalúa
// ensayos/capacidad/perfil_tic.py.
//
// Configuración por variable de entorno:
//
//	FORMA     "seguido" gasta CPU sin parar; "ratos", de a ratos de menos de 1 ms;
//	          "fases", sin parar y haciendo siempre lo mismo después de cada
//	          freno de la cuota
//	POR_SEG   muestras por segundo que pide el perfil (por defecto 100, lo de
//	          Go). Con 0 no se perfila: lo mira perf desde afuera
//	SEGUNDOS  cuánto dura la medición (por defecto 60)
//	ANTES     segundos que espera quieto antes de medir, y DESPUES, los que sigue
//	DESPUES   vivo al terminar (por defecto 0). Son para perf: tiene que
//	          engancharse antes, y leer los nombres del programa después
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
	"sync/atomic"
	"time"
)

const (
	// Go usa 2 hilos de ejecución en el núcleo con todas las cuotas que se midieron.
	hilos = 2
	// CPU del contenedor en nanosegundos, en el cgroup v1 de Docker Desktop.
	rutaCPU    = "/sys/fs/cgroup/cpuacct/cpuacct.usage"
	rutaKernel = "/proc/config.gz"
	// El reloj que también usa perf: dice qué parte de lo que grabó es la medida.
	rutaUptime = "/proc/uptime"
)

type resultado struct {
	Forma       string   `json:"forma"`
	PorSegundo  int      `json:"por_segundo"`
	Segundos    float64  `json:"segundos"`
	DesdeUptime float64  `json:"desde_uptime"`
	HastaUptime float64  `json:"hasta_uptime"`
	CPUCgroupNs int64    `json:"cpu_cgroup_ns"`
	Vueltas     [3]int64 `json:"vueltas"` // las de cada función: el reparto verdadero
	Kernel      []string `json:"kernel"`  // el tic y lo que cambia cómo se cuenta
	Go          string   `json:"go"`
	Perfil      []byte   `json:"perfil"` // pprof comprimido; en JSON va en base64
}

func main() {
	forma := os.Getenv("FORMA")
	f, ok := formas[forma]
	if !ok {
		log.Fatalf("FORMA %q: tiene que ser seguido, ratos o fases", forma)
	}
	porSeg, segundos := entero("POR_SEG", 100), entero("SEGUNDOS", 60)
	if segundos == 0 {
		log.Fatal("SEGUNDOS tiene que ser mayor que cero")
	}
	time.Sleep(time.Duration(entero("ANTES", 0)) * time.Second)
	runtime.GOMAXPROCS(hilos)
	vueltas := vueltasPorMs()
	var horas []float64 // una por cada lectura de la CPU: al empezar y al terminar
	r, err := medir(func(fin <-chan struct{}) { f.gastar(vueltas, fin) }, f.goroutines, porSeg, time.Duration(segundos)*time.Second,
		func() (int64, error) {
			h, err := leerUptime(rutaUptime)
			if err != nil {
				return 0, err
			}
			horas = append(horas, h)
			return leerCPU(rutaCPU)
		})
	if err != nil {
		log.Fatal(err)
	}
	r.DesdeUptime, r.HastaUptime = horas[0], horas[1]
	r.Forma, r.Go = forma, runtime.Version()
	if r.Kernel, err = opcionesDelKernel(rutaKernel); err != nil {
		log.Fatal(err)
	}
	if err := json.NewEncoder(os.Stdout).Encode(r); err != nil {
		log.Fatal(err)
	}
	time.Sleep(time.Duration(entero("DESPUES", 0)) * time.Second)
}

func entero(nombre string, defecto int) int {
	v := os.Getenv(nombre)
	if v == "" {
		return defecto
	}
	n, err := strconv.Atoi(v)
	if err != nil || n < 0 {
		log.Fatalf("%s %q: tiene que ser un entero, cero o mayor", nombre, v)
	}
	return n
}

type forma struct {
	goroutines int
	gastar     func(vueltas int, fin <-chan struct{})
}

var formas = map[string]forma{
	"seguido": {hilos, func(vueltas int, fin <-chan struct{}) {
		for !cerrado(fin) {
			repartir(vueltas)
		}
	}},
	// Cuatro goroutines piden juntas unos 0,7 núcleos, como el núcleo a 2.400
	// ev/s: con 0,25 y con 0,50 la cuota se llena. Las duraciones van al azar para
	// no quedar alineadas con el reloj del kernel, y las pausas son de más de 1 ms
	// porque Go redondea a 1 ms las más cortas.
	"ratos": {4, func(vueltas int, fin <-chan struct{}) {
		for !cerrado(fin) {
			repartir(vueltas/10 + rand.IntN(vueltas*8/10))
			time.Sleep(time.Millisecond + rand.N(2*time.Millisecond))
		}
	}},
}

// Con 0,25 de CPU, la cuota le da a cada hilo unos 12 ms de cada 100. "fases"
// reparte esos 12 ms en orden y vuelve a empezar después de cada freno. Si el
// perfil mirara siempre el mismo momento de cada período, acá se vería.
const (
	rafaga   = 12 * time.Millisecond
	paso     = rafaga / 120
	hayFreno = 5 * time.Millisecond
)

func init() {
	formas["fases"] = forma{hilos, func(vueltas int, fin <-chan struct{}) {
		n := int(int64(vueltas) * int64(paso) / int64(time.Millisecond))
		hecho, antes := time.Duration(0), time.Now()
		for !cerrado(fin) {
			switch {
			case hecho < rafaga*70/100:
				hacer(0, n)
			case hecho < rafaga*90/100:
				hacer(1, n)
			default:
				hacer(2, n)
			}
			ahora := time.Now()
			hecho += paso
			if hecho >= rafaga || ahora.Sub(antes) > hayFreno {
				hecho = 0
			}
			antes = ahora
		}
	}}
}

func cerrado(fin <-chan struct{}) bool {
	select {
	case <-fin:
		return true
	default:
		return false
	}
}

// repartir hace n vueltas entre las tres funciones. Van siempre en el mismo
// orden, como los pasos de una petición: si el perfil mirara más el comienzo de
// cada rato que el final, el reparto saldría torcido.
func repartir(n int) {
	hacer(0, n*70/100)
	hacer(1, n*20/100)
	hacer(2, n*10/100)
}

var hechas [3]atomic.Int64

func hacer(cual, n int) {
	runtime.KeepAlive([...]func(uint64, int) uint64{trabajoA, trabajoB, trabajoC}[cual](uint64(n), n))
	hechas[cual].Add(int64(n))
}

func vueltas() (v [3]int64) {
	for i := range v {
		v[i] = hechas[i].Load()
	}
	return v
}

// Las tres hacen el mismo trabajo por vuelta: así la parte de CPU de cada una es
// la parte de vueltas que recibe, también si la cuota frena al programa.

//go:noinline
func trabajoA(x uint64, n int) uint64 {
	for range n {
		x = x*6364136223846793005 + 1442695040888963407
	}
	return x
}

//go:noinline
func trabajoB(x uint64, n int) uint64 {
	for range n {
		x = x*6364136223846793005 + 1442695040888963407
	}
	return x
}

//go:noinline
func trabajoC(x uint64, n int) uint64 {
	for range n {
		x = x*6364136223846793005 + 1442695040888963407
	}
	return x
}

// vueltasPorMs se queda con la prueba más rápida: la cuota puede frenar las demás.
func vueltasPorMs() int {
	const n = 200_000
	menor := time.Hour
	for range 50 {
		t := time.Now()
		runtime.KeepAlive(trabajoA(1, n))
		menor = min(menor, time.Since(t))
	}
	if menor <= 0 { // el reloj de Windows no llega a medirlo; en Linux no pasa
		menor = 100 * time.Microsecond
	}
	return int(n * time.Millisecond / menor)
}

// medir perfila a gastar. cpu lee los nanosegundos de CPU del contenedor.
func medir(gastar func(<-chan struct{}), goroutines, porSeg int, d time.Duration, cpu func() (int64, error)) (resultado, error) {
	fin := make(chan struct{})
	defer close(fin)
	for range goroutines {
		go gastar(fin)
	}
	time.Sleep(d / 30) // que arranquen antes de medir

	var perfil bytes.Buffer
	if porSeg != 0 {
		if porSeg != 100 {
			// Lo mismo que hace el núcleo (cmd/nucleo/perfil.go): StartCPUProfile
			// pide siempre 100, pero Go conserva la frecuencia que ya está puesta y
			// escribe un aviso en stderr.
			runtime.SetCPUProfileRate(porSeg)
		}
		if err := pprof.StartCPUProfile(&perfil); err != nil {
			return resultado{}, err
		}
	}
	// Las dos lecturas van adentro del perfil, para no contarle CPU que no vio.
	antes, err := cpu()
	v := vueltas()
	inicio := time.Now()
	if err == nil {
		time.Sleep(d)
	}
	duracion := time.Since(inicio)
	despues, err2 := cpu()
	for i, x := range vueltas() {
		v[i] = x - v[i]
	}
	pprof.StopCPUProfile()
	if err != nil {
		return resultado{}, err
	}
	if err2 != nil {
		return resultado{}, err2
	}
	return resultado{PorSegundo: porSeg, Segundos: duracion.Seconds(), CPUCgroupNs: despues - antes, Vueltas: v, Perfil: perfil.Bytes()}, nil
}

func leerCPU(ruta string) (int64, error) {
	b, err := os.ReadFile(ruta)
	if err != nil {
		return 0, err
	}
	return strconv.ParseInt(strings.TrimSpace(string(b)), 10, 64)
}

func leerUptime(ruta string) (float64, error) {
	b, err := os.ReadFile(ruta)
	if err != nil {
		return 0, err
	}
	primero, _, _ := strings.Cut(string(b), " ")
	return strconv.ParseFloat(primero, 64)
}

var opciones = regexp.MustCompile(`(?m)^CONFIG_(?:HZ|NO_HZ\w*|HIGH_RES_TIMERS|POSIX_CPU_TIMERS_TASK_WORK|PERF_EVENTS)=\S+$`)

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
