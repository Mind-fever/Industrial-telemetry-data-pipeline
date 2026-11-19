package metricas

import (
	"context"
	"encoding/json"
	"math"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

// Un entero mayor que 2^53 no entra exacto en un float64. En la muestra viaja
// como entero y vuelve igual.
func TestEnteroMayorQue2a53(t *testing.T) {
	const grande = int64(1)<<53 + 1 // 9007199254740993
	m := Muestra{Medicion: "contadores", Enteros: map[string]int64{"leidas": grande}, Timestamp: 1}
	datos, err := json.Marshal(m)
	if err != nil {
		t.Fatal(err)
	}
	var vuelta Muestra
	if err := json.Unmarshal(datos, &vuelta); err != nil {
		t.Fatal(err)
	}
	if vuelta.Enteros["leidas"] != grande {
		t.Fatalf("leidas = %d, se esperaba %d", vuelta.Enteros["leidas"], grande)
	}
}

func TestEnteroSatura(t *testing.T) {
	if Entero(math.MaxUint64) != math.MaxInt64 || Entero(7) != 7 {
		t.Fatal("Entero tiene que saturar en MaxInt64 y no tocar los valores chicos")
	}
}

// tomaFija devuelve una muestra por toma y cuenta las tomas.
func tomaFija(tomas *atomic.Int64) func(int64) []Muestra {
	return func(ts int64) []Muestra {
		tomas.Add(1)
		return []Muestra{{Medicion: "contadores", Enteros: map[string]int64{"x": 1}, Timestamp: ts}}
	}
}

// Con la conexión caída, la muestra se cuenta sin llamar a la función de
// publicación.
func TestDesconectadoNoIntentaPublicar(t *testing.T) {
	var tomas, llamadas atomic.Int64
	p := Nuevo(Config{
		Componente: "prueba",
		Periodo:    time.Hour,
		Conectado:  func() bool { return false },
		Publicar:   func(string, []byte) error { llamadas.Add(1); return nil },
		Tomar:      tomaFija(&tomas),
	})

	p.Final()

	if llamadas.Load() != 0 || p.NoPublicadas() != 1 {
		t.Fatalf("llamadas=%d no_publicadas=%d", llamadas.Load(), p.NoPublicadas())
	}
}

// Una publicación que queda esperando su confirmación (como con NATS justo
// desconectándose) no frena las tomas siguientes. Hay como máximo una
// publicación en curso y una toma en la cola; las demás se omiten y se
// cuentan.
func TestPublicacionDemoradaNoFrenaLasTomas(t *testing.T) {
	var tomas atomic.Int64
	var enCurso, maxEnCurso atomic.Int64
	liberar := make(chan struct{})
	var once sync.Once
	p := Nuevo(Config{
		Componente: "prueba",
		Periodo:    10 * time.Millisecond,
		Conectado:  func() bool { return true },
		Publicar: func(string, []byte) error {
			n := enCurso.Add(1)
			defer enCurso.Add(-1)
			if n > maxEnCurso.Load() {
				maxEnCurso.Store(n)
			}
			<-liberar
			return nil
		},
		Tomar: tomaFija(&tomas),
	})
	ctx, cancelar := context.WithCancel(context.Background())
	defer cancelar()
	defer once.Do(func() { close(liberar) })
	p.Arrancar(ctx)

	time.Sleep(200 * time.Millisecond) // vencen varios períodos con la publicación trabada
	cancelar()                         // deja de tomar; la publicación sigue trabada
	time.Sleep(30 * time.Millisecond)

	if tomas.Load() < 5 {
		t.Fatalf("solo %d tomas: la publicación trabada frenó la toma", tomas.Load())
	}
	// Una toma se está publicando y otra espera en la cola: el resto se omitió.
	if omitidas := p.NoPublicadas(); omitidas != uint64(tomas.Load()-2) {
		t.Fatalf("no_publicadas=%d con %d tomas, se esperaban %d", omitidas, tomas.Load(), tomas.Load()-2)
	}
	if maxEnCurso.Load() != 1 {
		t.Fatalf("%d publicaciones simultáneas, se esperaba una", maxEnCurso.Load())
	}
}

// Una publicación que falla (por ejemplo, sin PubAck a tiempo) se cuenta.
func TestPublicacionFallidaSeCuenta(t *testing.T) {
	var tomas atomic.Int64
	p := Nuevo(Config{
		Componente: "prueba",
		Periodo:    time.Hour,
		Conectado:  func() bool { return true },
		Publicar:   func(string, []byte) error { return context.DeadlineExceeded },
		Tomar:      tomaFija(&tomas),
	})

	p.Final()

	if p.NoPublicadas() != 1 {
		t.Fatalf("no_publicadas=%d", p.NoPublicadas())
	}
}

// La muestra sale en el subject del componente y con el timestamp de la toma.
func TestSubjectYTimestamp(t *testing.T) {
	var subject string
	var recibida Muestra
	p := Nuevo(Config{
		Componente: "adaptador-modbus-01",
		Periodo:    time.Hour,
		Conectado:  func() bool { return true },
		Publicar: func(s string, datos []byte) error {
			subject = s
			return json.Unmarshal(datos, &recibida)
		},
		Tomar: func(ts int64) []Muestra {
			return []Muestra{{Medicion: "contadores", Enteros: map[string]int64{"x": 1}, Timestamp: ts}}
		},
	})
	antes := time.Now().UnixNano()

	p.Final()

	if subject != "metricas.adaptador-modbus-01" || recibida.Timestamp < antes || p.NoPublicadas() != 0 {
		t.Fatalf("subject=%q timestamp=%d (antes=%d) no_publicadas=%d", subject, recibida.Timestamp, antes, p.NoPublicadas())
	}
}

// Sin servidor NATS, la conexión en segundo plano vuelve enseguida: el
// adaptador puede adquirir. Hasta que haya conexión, el estado es
// desconectado y la publicación falla.
func TestConectarEnSegundoPlanoNoEspera(t *testing.T) {
	inicio := time.Now()
	conexion, publicar := ConectarEnSegundoPlano("nats://127.0.0.1:1", "prueba")
	if d := time.Since(inicio); d > 100*time.Millisecond {
		t.Fatalf("tardó %s en volver", d)
	}
	if conexion.Conectado() {
		t.Fatal("sin servidor no puede figurar conectado")
	}
	if err := publicar("metricas.prueba", []byte("{}")); err == nil {
		t.Fatal("sin conexión la publicación tenía que fallar")
	}
}

// Cierre con una publicación en curso y otra toma en la cola: ninguna muestra
// desaparece de la contabilidad, la final se toma una sola vez, incluye el
// último incremento del componente y refleja el descarte de la cola.
func TestCierreOrdenado(t *testing.T) {
	var contador atomic.Int64 // un contador del componente
	var tomas, confirmadas atomic.Int64
	var ultima Muestra
	var mu sync.Mutex
	liberar := make(chan struct{})
	var p *Publicador
	p = Nuevo(Config{
		Componente: "prueba",
		Periodo:    10 * time.Millisecond,
		Conectado:  func() bool { return true },
		Publicar: func(_ string, datos []byte) error {
			<-liberar
			confirmadas.Add(1)
			mu.Lock()
			defer mu.Unlock()
			return json.Unmarshal(datos, &ultima)
		},
		Tomar: func(ts int64) []Muestra {
			tomas.Add(1)
			return []Muestra{{Medicion: "contadores", Timestamp: ts, Enteros: map[string]int64{
				"x":                      contador.Load(),
				"metricas_no_publicadas": Entero(p.NoPublicadas()),
			}}}
		},
	})
	ctx, cancelar := context.WithCancel(context.Background())
	p.Arrancar(ctx)
	termino := p.terminado

	time.Sleep(60 * time.Millisecond) // una toma publicándose, otra en la cola, el resto omitidas
	cancelar()
	contador.Add(1) // el componente termina su trabajo después de cancelar
	close(liberar)  // la publicación en curso termina
	<-termino
	tomadasAntes := tomas.Load()

	p.Final()
	p.Final() // una segunda llamada no toma otra

	if tomas.Load() != tomadasAntes+1 {
		t.Fatalf("tomas después del cierre: %d, se esperaba una", tomas.Load()-tomadasAntes)
	}
	// Cada toma anterior a la final quedó confirmada o contada.
	if got := confirmadas.Load() - 1 + int64(p.NoPublicadas()); got != tomadasAntes {
		t.Fatalf("confirmadas=%d no_publicadas=%d con %d tomas antes de la final", confirmadas.Load()-1, p.NoPublicadas(), tomadasAntes)
	}
	if ultima.Enteros["x"] != 1 {
		t.Fatalf("la final no incluye el último incremento: x=%d", ultima.Enteros["x"])
	}
	if ultima.Enteros["metricas_no_publicadas"] != int64(p.NoPublicadas()) || p.NoPublicadas() != uint64(tomadasAntes-1) {
		t.Fatalf("la final dice %d no publicadas; el contador es %d con %d tomas (una confirmada)",
			ultima.Enteros["metricas_no_publicadas"], p.NoPublicadas(), tomadasAntes)
	}
}

// Apagado inmediato después de arrancar: aunque la rutina de la toma periódica
// todavía no haya empezado, Final la espera. La final se toma una sola vez y
// después de ella no se produce ninguna otra toma.
func TestApagadoInmediato(t *testing.T) {
	for i := 0; i < 200; i++ {
		var tomas atomic.Int64
		var despuesDeFinal atomic.Bool
		var tardias atomic.Int64
		p := Nuevo(Config{
			Componente: "prueba",
			Periodo:    time.Hour,
			Conectado:  func() bool { return true },
			Publicar:   func(string, []byte) error { return nil },
			Tomar: func(ts int64) []Muestra {
				tomas.Add(1)
				if despuesDeFinal.Load() {
					tardias.Add(1)
				}
				return []Muestra{{Medicion: "contadores", Enteros: map[string]int64{"x": 1}, Timestamp: ts}}
			},
		})
		ctx, cancelar := context.WithCancel(context.Background())
		p.Arrancar(ctx)
		cancelar()
		p.Final()
		despuesDeFinal.Store(true)
		time.Sleep(time.Millisecond)

		if tardias.Load() != 0 {
			t.Fatalf("corrida %d: %d tomas después de la final", i, tardias.Load())
		}
		// La inicial y la final; la inicial quedó publicada o contada.
		if tomas.Load() != 2 {
			t.Fatalf("corrida %d: %d tomas, se esperaban la inicial y la final", i, tomas.Load())
		}
	}
}
