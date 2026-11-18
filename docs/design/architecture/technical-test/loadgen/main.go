// Herramienta de carga para la prueba técnica de A4. No es código del prototipo.
// Modos:
//   pipeline: publica telemetría en JetStream a una tasa dada, la consume con ack
//             después de escribir en InfluxDB, consulta Grafana y sondea el simulador Modbus.
//   lleno:    llena un stream chico WorkQueue + DiscardNew sin consumidor y muestra el rechazo.
//   sim:      simulador Modbus TCP mínimo (servidor con registros que cambian cada segundo).
package main

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"math/rand"
	"net/http"
	"net/url"
	"os"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/nats-io/nats.go"
	"github.com/nats-io/nats.go/jetstream"
	"github.com/simonvetter/modbus"
)

type lectura struct {
	Fuente  string  `json:"fuente"`
	Equipo  string  `json:"equipo"`
	Var     string  `json:"var"`
	Valor   float64 `json:"valor"`
	TsNanos int64   `json:"ts"`
}

func env(k, d string) string {
	if v := os.Getenv(k); v != "" {
		return v
	}
	return d
}

func main() {
	switch env("MODO", "pipeline") {
	case "sim":
		simulador()
	case "lleno":
		lleno()
	default:
		pipeline()
	}
}

// ---------- simulador Modbus ----------

type regs struct {
	mu sync.Mutex
	v  [200]uint16
}

func (r *regs) HandleCoils(req *modbus.CoilsRequest) ([]bool, error) { return nil, modbus.ErrIllegalFunction }
func (r *regs) HandleDiscreteInputs(req *modbus.DiscreteInputsRequest) ([]bool, error) {
	return nil, modbus.ErrIllegalFunction
}
func (r *regs) HandleInputRegisters(req *modbus.InputRegistersRequest) ([]uint16, error) {
	return nil, modbus.ErrIllegalFunction
}
func (r *regs) HandleHoldingRegisters(req *modbus.HoldingRegistersRequest) ([]uint16, error) {
	r.mu.Lock()
	defer r.mu.Unlock()
	if int(req.Addr)+int(req.Quantity) > len(r.v) {
		return nil, modbus.ErrIllegalDataAddress
	}
	out := make([]uint16, req.Quantity)
	copy(out, r.v[req.Addr:int(req.Addr)+int(req.Quantity)])
	return out, nil
}

func simulador() {
	h := &regs{}
	srv, err := modbus.NewServer(&modbus.ServerConfiguration{URL: "tcp://0.0.0.0:5020", MaxClients: 10, Timeout: 30 * time.Second}, h)
	if err != nil {
		log.Fatal(err)
	}
	if err := srv.Start(); err != nil {
		log.Fatal(err)
	}
	log.Println("simulador Modbus en :5020")
	for range time.Tick(time.Second) {
		h.mu.Lock()
		for i := range h.v {
			h.v[i] = uint16(200 + rand.Intn(50))
		}
		h.mu.Unlock()
	}
}

// ---------- stream lleno (DiscardNew) ----------

func lleno() {
	nc, err := nats.Connect(env("NATS_URL", "nats://nats:4222"))
	if err != nil {
		log.Fatal(err)
	}
	js, _ := jetstream.New(nc)
	ctx := context.Background()
	_ = js.DeleteStream(ctx, "PRUEBA_LLENO")
	_, err = js.CreateStream(ctx, jetstream.StreamConfig{
		Name: "PRUEBA_LLENO", Subjects: []string{"lleno.>"},
		Retention: jetstream.WorkQueuePolicy, Storage: jetstream.FileStorage,
		MaxBytes: 1 << 20, Discard: jetstream.DiscardNew,
	})
	if err != nil {
		log.Fatal("crear stream: ", err)
	}
	payload := bytes.Repeat([]byte("x"), 200)
	for i := 0; ; i++ {
		_, err := js.Publish(ctx, "lleno.a", payload)
		if err != nil {
			fmt.Printf("RESULTADO lleno: rechazo en el mensaje %d: %v\n", i, err)
			break
		}
	}
	info, _ := js.Stream(ctx, "PRUEBA_LLENO")
	st := info.CachedInfo().State
	fmt.Printf("RESULTADO lleno: estado del stream msgs=%d bytes=%d\n", st.Msgs, st.Bytes)
	_ = js.DeleteStream(ctx, "PRUEBA_LLENO")
}

// ---------- pipeline ----------

var publicados, rechazados, persistidos, erroresInflux, lecturasModbus, consultasGrafana, erroresGrafana atomic.Int64

func pipeline() {
	nc, err := nats.Connect(env("NATS_URL", "nats://nats:4222"), nats.MaxReconnects(-1))
	if err != nil {
		log.Fatal(err)
	}
	js, _ := jetstream.New(nc)
	ctx := context.Background()
	_ = js.DeleteStream(ctx, "TELEMETRIA")
	s, err := js.CreateStream(ctx, jetstream.StreamConfig{
		Name: "TELEMETRIA", Subjects: []string{"tel.>"},
		Retention: jetstream.WorkQueuePolicy, Storage: jetstream.FileStorage,
		MaxBytes: 256 << 20, Discard: jetstream.DiscardNew, Duplicates: 2 * time.Minute,
	})
	if err != nil {
		log.Fatal("crear stream: ", err)
	}
	cons, err := s.CreateOrUpdateConsumer(ctx, jetstream.ConsumerConfig{
		Durable: "persistencia", AckPolicy: jetstream.AckExplicitPolicy, MaxAckPending: 20000,
	})
	if err != nil {
		log.Fatal(err)
	}

	go consumidor(cons)
	go modbusPoll()
	go grafanaPoll()
	go reporte(js)

	// fases: "tasa:segundos,tasa:segundos,..."
	for _, f := range strings.Split(env("FASES", "1000:240,5000:120,1000:120"), ",") {
		p := strings.Split(f, ":")
		tasa, _ := strconv.Atoi(p[0])
		seg, _ := strconv.Atoi(p[1])
		log.Printf("FASE tasa=%d msg/s durante %d s", tasa, seg)
		publicar(js, tasa, time.Duration(seg)*time.Second)
	}
	time.Sleep(20 * time.Second)
	log.Printf("FIN publicados=%d rechazados=%d persistidos=%d erroresInflux=%d modbus=%d grafana=%d/%d",
		publicados.Load(), rechazados.Load(), persistidos.Load(), erroresInflux.Load(), lecturasModbus.Load(),
		consultasGrafana.Load(), erroresGrafana.Load())
}

func publicar(js jetstream.JetStream, tasa int, dur time.Duration) {
	fin := time.Now().Add(dur)
	tick := time.NewTicker(10 * time.Millisecond)
	defer tick.Stop()
	porTick := tasa / 100
	var seq int64
	for time.Now().Before(fin) {
		<-tick.C
		for i := 0; i < porTick; i++ {
			seq++
			// Cada campo sale de una parte distinta de seq: 2 fuentes × 50 equipos × 10 variables = 1000 series.
			fuente := "modbus"
			if seq%2 == 0 {
				fuente = "mqtt"
			}
			l := lectura{Fuente: fuente, Equipo: fmt.Sprintf("eq%02d", (seq/2)%50), Var: fmt.Sprintf("v%d", (seq/100)%10),
				Valor: rand.Float64() * 100, TsNanos: time.Now().UnixNano()}
			b, _ := json.Marshal(l)
			m := &nats.Msg{Subject: "tel." + fuente, Data: b, Header: nats.Header{}}
			m.Header.Set(nats.MsgIdHdr, fmt.Sprintf("%s-%s-%s-%d", l.Fuente, l.Equipo, l.Var, l.TsNanos))
			if _, err := js.PublishMsgAsync(m); err != nil {
				rechazados.Add(1)
				continue
			}
			publicados.Add(1)
		}
	}
	select {
	case <-js.PublishAsyncComplete():
	case <-time.After(10 * time.Second):
	}
}

func consumidor(cons jetstream.Consumer) {
	influx := env("INFLUX_URL", "http://influxdb:8086") + "/write?db=telemetria&precision=ns"
	for {
		batch, err := cons.Fetch(1000, jetstream.FetchMaxWait(time.Second))
		if err != nil {
			time.Sleep(200 * time.Millisecond)
			continue
		}
		var msgs []jetstream.Msg
		var buf bytes.Buffer
		for m := range batch.Messages() {
			var l lectura
			if json.Unmarshal(m.Data(), &l) != nil {
				_ = m.Term()
				continue
			}
			fmt.Fprintf(&buf, "telemetria,fuente=%s,equipo=%s,var=%s valor=%f %d\n", l.Fuente, l.Equipo, l.Var, l.Valor, l.TsNanos)
			msgs = append(msgs, m)
		}
		if len(msgs) == 0 {
			continue
		}
		resp, err := http.Post(influx, "text/plain", &buf)
		ok := err == nil && resp.StatusCode == 204
		if resp != nil {
			io.Copy(io.Discard, resp.Body)
			resp.Body.Close()
		}
		if !ok {
			erroresInflux.Add(1)
			for _, m := range msgs {
				_ = m.Nak()
			}
			continue
		}
		for _, m := range msgs {
			_ = m.Ack()
		}
		persistidos.Add(int64(len(msgs)))
	}
}

func modbusPoll() {
	c, err := modbus.NewClient(&modbus.ClientConfiguration{URL: env("MODBUS_URL", "tcp://modbus-sim:5020"), Timeout: 2 * time.Second})
	if err != nil {
		log.Println("modbus:", err)
		return
	}
	for {
		if err := c.Open(); err == nil {
			break
		}
		time.Sleep(time.Second)
	}
	for range time.Tick(100 * time.Millisecond) {
		if _, err := c.ReadRegisters(0, 100, modbus.HOLDING_REGISTER); err == nil {
			lecturasModbus.Add(1)
		}
	}
}

func grafanaPoll() {
	q := `{"queries":[{"refId":"A","datasource":{"uid":"influx"},"rawQuery":true,"resultFormat":"time_series",` +
		`"query":"SELECT mean(valor) FROM telemetria WHERE time > now() - 5m GROUP BY time(10s), equipo"}],"from":"now-5m","to":"now"}`
	u := env("GRAFANA_URL", "http://grafana:3000") + "/api/ds/query"
	for range time.Tick(5 * time.Second) {
		req, _ := http.NewRequest("POST", u, strings.NewReader(q))
		req.SetBasicAuth("admin", "admin")
		req.Header.Set("Content-Type", "application/json")
		resp, err := http.DefaultClient.Do(req)
		if err != nil || resp.StatusCode != 200 {
			erroresGrafana.Add(1)
		}
		if resp != nil {
			io.Copy(io.Discard, resp.Body)
			resp.Body.Close()
		}
		consultasGrafana.Add(1)
	}
}

func reporte(js jetstream.JetStream) {
	for range time.Tick(10 * time.Second) {
		var pend uint64
		if s, err := js.Stream(context.Background(), "TELEMETRIA"); err == nil {
			pend = s.CachedInfo().State.Msgs
		}
		log.Printf("REPORTE publicados=%d rechazados=%d persistidos=%d pendientes=%d erroresInflux=%d modbus=%d grafana=%d (err %d)",
			publicados.Load(), rechazados.Load(), persistidos.Load(), pend, erroresInflux.Load(),
			lecturasModbus.Load(), consultasGrafana.Load(), erroresGrafana.Load())
	}
}

var _ = url.Values{}
