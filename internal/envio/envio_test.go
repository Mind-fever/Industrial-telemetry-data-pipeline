package envio

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"sync"
	"testing"
	"time"

	"github.com/Mind-fever/Industrial-telemetry-data-pipeline/internal/lectura"
)

var lecturaEjemplo = lectura.Lectura{
	Fuente: "modbus-01", Origen: "holding:0", Valor: 235, Timestamp: 1794830400000000000,
}

// nucleoFalso responde siempre con el código indicado y guarda lo que recibe.
type nucleoFalso struct {
	mu       sync.Mutex
	codigo   int
	recibido []lectura.Lectura
	rutas    []string
}

func (n *nucleoFalso) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	var l lectura.Lectura
	json.NewDecoder(r.Body).Decode(&l)
	n.mu.Lock()
	defer n.mu.Unlock()
	n.recibido = append(n.recibido, l)
	n.rutas = append(n.rutas, r.Method+" "+r.URL.Path)
	w.WriteHeader(n.codigo)
}

func (n *nucleoFalso) responder(codigo int) {
	n.mu.Lock()
	n.codigo = codigo
	n.mu.Unlock()
}

// peticion devuelve la petición número i (desde 0) o corta la prueba si no
// llegaron tantas.
func (n *nucleoFalso) peticion(t *testing.T, i int) (string, lectura.Lectura) {
	t.Helper()
	n.mu.Lock()
	defer n.mu.Unlock()
	if len(n.recibido) <= i {
		t.Fatalf("el núcleo recibió %d peticiones, quiero al menos %d", len(n.recibido), i+1)
	}
	return n.rutas[i], n.recibido[i]
}

func (n *nucleoFalso) cantidad() int {
	n.mu.Lock()
	defer n.mu.Unlock()
	return len(n.recibido)
}

func nuevoParaPrueba(t *testing.T, codigo int) (*Enviador, *nucleoFalso, *Contadores) {
	t.Helper()
	n := &nucleoFalso{codigo: codigo}
	srv := httptest.NewServer(n)
	t.Cleanup(srv.Close)
	c := &Contadores{}
	return Nuevo(srv.URL, 10, time.Second, 10*time.Millisecond, c), n, c
}

func TestNucleoAcepta204(t *testing.T) {
	e, n, c := nuevoParaPrueba(t, http.StatusNoContent)
	e.Encolar(lecturaEjemplo)

	e.intentar(context.Background())

	if c.Enviadas.Load() != 1 || e.Pendientes() != 0 {
		t.Errorf("enviadas %d, pendientes %d; quiero 1 y 0", c.Enviadas.Load(), e.Pendientes())
	}
	ruta, recibida := n.peticion(t, 0)
	if ruta != "POST /lecturas" {
		t.Errorf("petición %q, quiero POST /lecturas", ruta)
	}
	if recibida != lecturaEjemplo {
		t.Errorf("el núcleo recibió %+v, quiero %+v", recibida, lecturaEjemplo)
	}
}

func TestNucleoRechaza422YNoSeReenvia(t *testing.T) {
	e, n, c := nuevoParaPrueba(t, http.StatusUnprocessableEntity)
	e.Encolar(lecturaEjemplo)

	e.intentar(context.Background())
	e.intentar(context.Background()) // la cola ya está vacía: no hay segundo envío

	if c.Rechazadas.Load() != 1 || e.Pendientes() != 0 || n.cantidad() != 1 {
		t.Errorf("rechazadas %d, pendientes %d, envíos %d; quiero 1, 0 y 1",
			c.Rechazadas.Load(), e.Pendientes(), n.cantidad())
	}
}

func TestMensajeriaLlena503SeReintenta(t *testing.T) {
	e, n, c := nuevoParaPrueba(t, http.StatusServiceUnavailable)
	e.Encolar(lecturaEjemplo)

	e.intentar(context.Background())
	if e.Pendientes() != 1 || c.Rechazadas.Load() != 0 {
		t.Fatalf("tras el 503: pendientes %d, rechazadas %d; quiero 1 y 0", e.Pendientes(), c.Rechazadas.Load())
	}

	// El núcleo se recupera: el reintento entrega la misma lectura.
	n.responder(http.StatusNoContent)
	e.intentar(context.Background())
	if _, recibida := n.peticion(t, 1); recibida != lecturaEjemplo {
		t.Errorf("el reintento llevó %+v, quiero %+v", recibida, lecturaEjemplo)
	}
	if c.Enviadas.Load() != 1 || e.Pendientes() != 0 {
		t.Errorf("tras recuperarse: enviadas %d, pendientes %d; quiero 1 y 0", c.Enviadas.Load(), e.Pendientes())
	}
}

func TestRuta404NoEsRechazo(t *testing.T) {
	e, _, c := nuevoParaPrueba(t, http.StatusNotFound)
	e.Encolar(lecturaEjemplo)

	e.intentar(context.Background())

	// Un 404 es un error de configuración: la lectura no se pierde.
	if e.Pendientes() != 1 || c.Rechazadas.Load() != 0 {
		t.Errorf("pendientes %d, rechazadas %d; quiero 1 y 0", e.Pendientes(), c.Rechazadas.Load())
	}
}

func TestRedireccionNoSeSigue(t *testing.T) {
	destino := &nucleoFalso{codigo: http.StatusNoContent}
	srvDestino := httptest.NewServer(destino)
	defer srvDestino.Close()
	origen := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		http.Redirect(w, r, srvDestino.URL+lectura.Ruta, http.StatusFound)
	}))
	defer origen.Close()
	c := &Contadores{}
	e := Nuevo(origen.URL, 10, time.Second, 10*time.Millisecond, c)
	e.Encolar(lecturaEjemplo)

	e.intentar(context.Background())

	// El 302 es "otra respuesta": la lectura queda y nadie la recibió.
	if e.Pendientes() != 1 || c.Enviadas.Load() != 0 || destino.cantidad() != 0 {
		t.Errorf("pendientes %d, enviadas %d, peticiones al destino %d; quiero 1, 0 y 0",
			e.Pendientes(), c.Enviadas.Load(), destino.cantidad())
	}
}

func TestNucleoCaidoConservaLaLectura(t *testing.T) {
	srv := httptest.NewServer(&nucleoFalso{codigo: http.StatusNoContent})
	srv.Close() // nadie escucha en esa dirección
	c := &Contadores{}
	e := Nuevo(srv.URL, 10, time.Second, 10*time.Millisecond, c)
	e.Encolar(lecturaEjemplo)

	e.intentar(context.Background())

	if e.Pendientes() != 1 || c.Enviadas.Load() != 0 {
		t.Errorf("pendientes %d, enviadas %d; quiero 1 y 0", e.Pendientes(), c.Enviadas.Load())
	}
}

func TestBufferLlenoDescartaYCuenta(t *testing.T) {
	c := &Contadores{}
	e := Nuevo("http://no-se-usa", 2, time.Second, time.Second, c)

	for i := 0; i < 3; i++ {
		e.Encolar(lecturaEjemplo)
	}

	if e.Pendientes() != 2 || c.Descartadas.Load() != 1 {
		t.Errorf("pendientes %d, descartadas %d; quiero 2 y 1", e.Pendientes(), c.Descartadas.Load())
	}
}

func TestAlVolverElNucleoSeEntreganEnOrden(t *testing.T) {
	e, n, c := nuevoParaPrueba(t, http.StatusServiceUnavailable)
	for i := int64(1); i <= 3; i++ {
		l := lecturaEjemplo
		l.Timestamp = i
		e.Encolar(l)
	}
	ctx, cancelar := context.WithCancel(context.Background())
	defer cancelar()
	go e.Ejecutar(ctx)

	time.Sleep(50 * time.Millisecond) // varios intentos fallidos
	n.responder(http.StatusNoContent)

	limite := time.Now().Add(2 * time.Second)
	for c.Enviadas.Load() < 3 && time.Now().Before(limite) {
		time.Sleep(5 * time.Millisecond)
	}
	cancelar()

	if c.Enviadas.Load() != 3 {
		t.Fatalf("enviadas %d, quiero 3", c.Enviadas.Load())
	}
	// Las tres últimas peticiones son las aceptadas, en el orden de llegada.
	total := n.cantidad()
	for i, quiero := range []int64{1, 2, 3} {
		if _, l := n.peticion(t, total-3+i); l.Timestamp != quiero {
			t.Errorf("aceptada %d: timestamp %d, quiero %d", i+1, l.Timestamp, quiero)
		}
	}
}
