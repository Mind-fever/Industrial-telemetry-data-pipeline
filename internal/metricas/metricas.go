// Package metricas toma y publica las métricas de los componentes propios en
// el stream de métricas de JetStream (A4, 4.8; A6, 6.5). Cada muestra lleva su
// propio timestamp, fijado al tomarla, y la persistencia la escribe en
// InfluxDB con ese instante: durante un corte de la base, las muestras quedan
// en el stream y después ocupan su instante original.
//
// La toma de muestras y la publicación corren en rutinas separadas de la
// adquisición, del consumo y entre sí: una publicación demorada no frena la
// toma siguiente ni el log.
package metricas

import (
	"context"
	"encoding/json"
	"errors"
	"log"
	"math"
	"sync"
	"sync/atomic"
	"time"

	"github.com/nats-io/nats.go"
	"github.com/nats-io/nats.go/jetstream"
)

// PrefijoSubject es el de las muestras: metricas.<componente>. El stream que
// lo captura lo crea la persistencia, que es su consumidora.
const PrefijoSubject = "metricas."

// Muestra es un punto de InfluxDB en JSON. Los campos van separados por tipo
// para que cada uno conserve siempre el mismo: un entero sale siempre como
// entero (123i en el formato de escritura) y un real siempre como real, aunque
// valga 3. Cada productor arma sus campos con tipos fijos.
type Muestra struct {
	Medicion  string             `json:"medicion"`
	Etiquetas map[string]string  `json:"etiquetas,omitempty"`
	Enteros   map[string]int64   `json:"enteros,omitempty"`
	Reales    map[string]float64 `json:"reales,omitempty"`
	// Timestamp es el instante en que se tomó la muestra, en nanosegundos
	// Unix. Se fija una sola vez: una reentrega cae sobre el mismo punto.
	Timestamp int64 `json:"timestamp"`
}

// Entero convierte un contador sin signo al entero con signo que guarda
// InfluxDB 1.x, saturando en vez de desbordar. Un contador acumulativo no
// llega a 2^63 en la práctica; la saturación evita un valor negativo.
func Entero(v uint64) int64 {
	if v > math.MaxInt64 {
		return math.MaxInt64
	}
	return int64(v)
}

// Conexion lleva el estado de la conexión con NATS a partir de los avisos de
// nats.go: la primera conexión exitosa (ConnectHandler), la desconexión y la
// reconexión. No se marca como disponible apenas vuelve Connect: con
// RetryOnFailedConnect, Connect devuelve aunque el servidor esté caído (en
// nats.go v1.47.0, la primera conexión se avisa por ConnectedCB y las
// siguientes por ReconnectedCB).
type Conexion struct {
	conectado atomic.Bool
}

// Conectado dice si el último aviso fue de conexión.
func (c *Conexion) Conectado() bool {
	return c.conectado.Load()
}

// Opciones devuelve los avisos que mantienen el estado, para sumar a
// nats.Connect.
func (c *Conexion) Opciones() []nats.Option {
	return []nats.Option{
		nats.ConnectHandler(func(nc *nats.Conn) {
			c.conectado.Store(true)
			log.Printf("NATS conectado a %s", nc.ConnectedUrl())
		}),
		nats.DisconnectErrHandler(func(_ *nats.Conn, err error) {
			c.conectado.Store(false)
			log.Printf("NATS desconectado: %v", err)
		}),
		nats.ReconnectHandler(func(nc *nats.Conn) {
			c.conectado.Store(true)
			log.Printf("NATS reconectado a %s", nc.ConnectedUrl())
		}),
	}
}

// ConectarEnSegundoPlano abre la conexión de un adaptador con NATS en otra
// rutina y devuelve enseguida el estado de la conexión y la función de
// publicación. Así el adaptador adquiere aunque NATS no esté: aun con
// RetryOnFailedConnect, el primer intento de nats.Connect es sincrónico, y con
// NATS detenido tardó unos 10 s en la verificación. Después, nats.go sigue
// intentando cada 2 s. Hasta que la conexión existe, la publicación falla y la
// muestra se cuenta como no publicada. Sin buffer de reconexión: lo publicado
// sin conexión falla en el acto en lugar de salir más tarde. La conexión se
// cierra al terminar el proceso.
func ConectarEnSegundoPlano(url, nombre string) (*Conexion, func(subject string, datos []byte) error) {
	c := &Conexion{}
	var js atomic.Pointer[jetstream.JetStream]
	go func() {
		opciones := append(c.Opciones(),
			nats.Name(nombre),
			nats.RetryOnFailedConnect(true),
			nats.MaxReconnects(-1),
			nats.ReconnectWait(2*time.Second),
			nats.ReconnectBufSize(-1),
		)
		nc, err := nats.Connect(url, opciones...)
		if err != nil {
			// Con RetryOnFailedConnect solo falla por una configuración
			// inválida (por ejemplo, la URL): no hay métricas, pero el
			// adaptador sigue adquiriendo.
			log.Printf("NATS: %v; el adaptador sigue sin métricas", err)
			return
		}
		j, err := jetstream.New(nc)
		if err != nil {
			log.Printf("JetStream: %v; el adaptador sigue sin métricas", err)
			return
		}
		js.Store(&j)
	}()
	publicar := func(subject string, datos []byte) error {
		j := js.Load()
		if j == nil {
			return errSinConexion
		}
		return PublicarEnJetStream(*j)(subject, datos)
	}
	return c, publicar
}

// errSinConexion: la conexión con NATS todavía no se abrió.
var errSinConexion = errors.New("la conexión con NATS todavía no se abrió")

// esperaPubAck acota cada publicación en JetStream.
const esperaPubAck = time.Second

// PublicarEnJetStream devuelve la función de publicación real: espera el
// PubAck hasta 1 s y no reintenta (los dos reintentos de nats.go ante "no
// responders" quedan apagados, como en el núcleo). Si el stream de métricas
// todavía no existe, la publicación falla y la muestra se cuenta.
func PublicarEnJetStream(js jetstream.JetStream) func(subject string, datos []byte) error {
	return func(subject string, datos []byte) error {
		ctx, cancelar := context.WithTimeout(context.Background(), esperaPubAck)
		defer cancelar()
		_, err := js.Publish(ctx, subject, datos, jetstream.WithRetryAttempts(0))
		return err
	}
}

// Config es lo que cada componente le da al publicador.
type Config struct {
	// Componente es el nombre del componente; el subject es
	// metricas.<Componente>.
	Componente string
	// Periodo entre tomas (10 s en los componentes).
	Periodo time.Duration
	// Conectado dice si se puede intentar publicar. Si devuelve false, la
	// muestra se cuenta sin intentar: con NATS caído, una publicación puede
	// quedar bloqueada varios segundos sin respetar el contexto (A9).
	Conectado func() bool
	// Publicar manda una muestra y espera la confirmación.
	Publicar func(subject string, datos []byte) error
	// Tomar arma las muestras del momento con el timestamp dado. También
	// escribe el log, así el log y las muestras salen de la misma toma.
	Tomar func(ts int64) []Muestra
}

// Publicador toma muestras cada período y las publica en otra rutina.
//
// Entre las dos rutinas hay una cola de un lugar: como máximo hay una toma
// publicándose y otra esperando. Si cuando llega una toma nueva la cola sigue
// ocupada (una publicación quedó esperando su confirmación), esa toma se omite
// entera y sus muestras se cuentan como no publicadas.
//
// El cierre lo controla un único flujo: la rutina que lanza Arrancar detiene
// la toma periódica y espera a que termine la publicación en curso; Final
// espera a esa rutina,
// descarta y cuenta la toma que haya quedado en la cola y recién entonces
// produce la muestra final, una sola vez.
type Publicador struct {
	cfg  Config
	cola chan []Muestra

	iniciado  atomic.Bool   // Arrancar ya se llamó
	terminado chan struct{} // se cierra cuando la rutina de Arrancar terminó del todo
	final     sync.Once

	// noPublicadas cuenta las muestras sin publicación confirmada: las
	// omitidas porque la cola estaba ocupada, las no intentadas por estar
	// desconectado y las que fallaron o no recibieron su PubAck a tiempo (de
	// resultado incierto: JetStream pudo haberlas guardado).
	noPublicadas atomic.Uint64

	fallando atomic.Bool // para registrar solo el primer fallo seguido
}

// Nuevo crea un publicador. No toma nada hasta Arrancar.
func Nuevo(cfg Config) *Publicador {
	return &Publicador{cfg: cfg, cola: make(chan []Muestra, 1), terminado: make(chan struct{})}
}

// NoPublicadas devuelve el contador acumulativo de muestras sin publicación
// confirmada, para incluirlo en las propias muestras.
func (p *Publicador) NoPublicadas() uint64 {
	return p.noPublicadas.Load()
}

// Arrancar lanza en otra rutina la toma periódica y vuelve enseguida. La marca
// de iniciado se registra antes de lanzar la rutina: si el apagado llega antes
// de que la rutina empiece, Final igual la espera, y la toma inicial no puede
// quedar encolada después de la final sin contarse.
func (p *Publicador) Arrancar(ctx context.Context) {
	p.iniciado.Store(true)
	go p.ejecutar(ctx)
}

// ejecutar toma una muestra al arrancar y después una por período, hasta que
// se cancela el contexto. La publicación corre en otra rutina. Al cancelarse,
// termina recién cuando la toma periódica se detuvo y la publicación en curso
// terminó con su resultado contado (hasta la espera del PubAck).
func (p *Publicador) ejecutar(ctx context.Context) {
	defer close(p.terminado)
	enviado := make(chan struct{})
	go func() {
		p.enviar(ctx)
		close(enviado)
	}()
	defer func() { <-enviado }()
	p.tomarYEncolar()
	t := time.NewTicker(p.cfg.Periodo)
	defer t.Stop()
	for {
		select {
		case <-t.C:
			p.tomarYEncolar()
		case <-ctx.Done():
			return
		}
	}
}

// Final produce la última muestra, una sola vez. Se llama en un cierre
// ordenado, después de cancelar el contexto de Arrancar y de que el componente
// terminó el trabajo que puede cambiar sus contadores. Espera a que la rutina
// de Arrancar termine, descarta y cuenta la toma que haya quedado en la cola y recién
// entonces toma la final, que así incluye el último incremento y ese descarte.
// Si el proceso termina de otra forma, esa muestra no existe, y el reinicio se
// reconoce igual por el cambio del campo arranque.
func (p *Publicador) Final() {
	p.final.Do(func() {
		if p.iniciado.Load() {
			<-p.terminado
		}
		select {
		case muestras := <-p.cola:
			p.noPublicadas.Add(uint64(len(muestras)))
			log.Printf("métricas: cierre; se descarta la toma pendiente (%d muestras) y se toma la final", len(muestras))
		default:
		}
		p.publicar(p.cfg.Tomar(time.Now().UnixNano()))
	})
}

func (p *Publicador) tomarYEncolar() {
	muestras := p.cfg.Tomar(time.Now().UnixNano())
	select {
	case p.cola <- muestras:
	default:
		p.noPublicadas.Add(uint64(len(muestras)))
		log.Printf("métricas: la publicación anterior sigue esperando confirmación; se omiten %d muestras", len(muestras))
	}
}

// enviar publica las tomas de la cola hasta que se cancela el contexto. Mira
// primero la cancelación, así una toma que quedó en la cola al cerrar la
// resuelve Final y no se publica a medias del cierre.
func (p *Publicador) enviar(ctx context.Context) {
	for {
		if ctx.Err() != nil {
			return
		}
		select {
		case muestras := <-p.cola:
			p.publicar(muestras)
		case <-ctx.Done():
			return
		}
	}
}

// publicar manda cada muestra si la conexión está disponible. Un fallo se
// cuenta; en el log queda solo el primero de una serie.
func (p *Publicador) publicar(muestras []Muestra) {
	subject := PrefijoSubject + p.cfg.Componente
	for _, m := range muestras {
		if !p.cfg.Conectado() {
			// El cambio de conexión ya quedó en el log (Conexion).
			p.noPublicadas.Add(1)
			continue
		}
		datos, err := json.Marshal(m)
		if err == nil {
			err = p.cfg.Publicar(subject, datos)
		}
		if err != nil {
			p.noPublicadas.Add(1)
			if !p.fallando.Swap(true) {
				log.Printf("métricas: publicación sin confirmar (se registra solo la primera hasta la próxima confirmada): %v", err)
			}
			continue
		}
		if p.fallando.Swap(false) {
			log.Print("métricas: publicación confirmada otra vez")
		}
	}
}
