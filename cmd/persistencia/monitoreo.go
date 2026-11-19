package main

import (
	"encoding/json"
	"fmt"
	"net/http"
	"strings"
	"time"

	"github.com/Mind-fever/Industrial-telemetry-data-pipeline/internal/metricas"
)

// monitoreo consulta el monitoreo HTTP de NATS (/varz y /jsz) y lo convierte
// en muestras (A4, 4.8: el estado de la mensajería lo publica la persistencia).
// Los nombres de los campos son los de nats-server v2.12.15 (server/monitor.go).
type monitoreo struct {
	base    string
	cliente *http.Client
}

// timeoutMonitoreo acota cada consulta, para que la toma de muestras no se
// demore más que una fracción del período.
const timeoutMonitoreo = 2 * time.Second

func nuevoMonitoreo(base string) *monitoreo {
	return &monitoreo{base: strings.TrimRight(base, "/"), cliente: &http.Client{Timeout: timeoutMonitoreo}}
}

// varz son los campos de /varz que se publican.
type varz struct {
	Mem           int64   `json:"mem"`
	CPU           float64 `json:"cpu"`
	Connections   int64   `json:"connections"`
	InMsgs        int64   `json:"in_msgs"`
	OutMsgs       int64   `json:"out_msgs"`
	SlowConsumers int64   `json:"slow_consumers"`
}

// jsz son los campos de /jsz?streams=true&consumers=true&config=true que se
// publican. max_bytes solo viene con config=true.
type jsz struct {
	Cuentas []struct {
		Streams []struct {
			Nombre string `json:"name"`
			Config struct {
				MaxBytes int64 `json:"max_bytes"`
			} `json:"config"`
			Estado struct {
				Mensajes     int64 `json:"messages"`
				Bytes        int64 `json:"bytes"`
				Consumidores int64 `json:"consumer_count"`
			} `json:"state"`
			Consumidores []struct {
				Nombre       string `json:"name"`
				Pendientes   int64  `json:"num_pending"`
				SinConfirmar int64  `json:"num_ack_pending"`
				Reentregados int64  `json:"num_redelivered"`
			} `json:"consumer_detail"`
		} `json:"stream_detail"`
	} `json:"account_details"`
}

// muestras devuelve la muestra de nats y las de jetstream con el timestamp de
// la toma. Si alguna consulta falla, devuelve lo que pudo y el error.
func (m *monitoreo) muestras(ts int64) ([]metricas.Muestra, error) {
	var ms []metricas.Muestra
	var v varz
	if err := m.leer("/varz", &v); err != nil {
		return nil, err
	}
	ms = append(ms, muestraDeVarz(v, ts))
	var j jsz
	if err := m.leer("/jsz?streams=true&consumers=true&config=true", &j); err != nil {
		return ms, err
	}
	return append(ms, muestrasDeJsz(j, ts)...), nil
}

func (m *monitoreo) leer(ruta string, destino any) error {
	resp, err := m.cliente.Get(m.base + ruta)
	if err != nil {
		return fmt.Errorf("monitoreo de NATS %s: %w", ruta, err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("monitoreo de NATS %s: respondió %d", ruta, resp.StatusCode)
	}
	if err := json.NewDecoder(resp.Body).Decode(destino); err != nil {
		return fmt.Errorf("monitoreo de NATS %s: %w", ruta, err)
	}
	return nil
}

// muestraDeVarz: la CPU es un real (porcentaje) aunque NATS la mande sin
// decimales; lo demás, enteros.
func muestraDeVarz(v varz, ts int64) metricas.Muestra {
	return metricas.Muestra{
		Medicion: "nats",
		Enteros: map[string]int64{
			"memoria_bytes":       v.Mem,
			"conexiones":          v.Connections,
			"mensajes_entrada":    v.InMsgs,
			"mensajes_salida":     v.OutMsgs,
			"consumidores_lentos": v.SlowConsumers,
		},
		Reales:    map[string]float64{"cpu": v.CPU},
		Timestamp: ts,
	}
}

// muestrasDeJsz: una muestra por stream y una por consumidor. Los nombres van
// en minúsculas, porque las etiquetas usan el alfabeto de A5, 5.3.
func muestrasDeJsz(j jsz, ts int64) []metricas.Muestra {
	var ms []metricas.Muestra
	for _, c := range j.Cuentas {
		for _, s := range c.Streams {
			stream := strings.ToLower(s.Nombre)
			ms = append(ms, metricas.Muestra{
				Medicion:  "jetstream_stream",
				Etiquetas: map[string]string{"stream": stream},
				Enteros: map[string]int64{
					"mensajes":     s.Estado.Mensajes,
					"bytes":        s.Estado.Bytes,
					"max_bytes":    s.Config.MaxBytes,
					"consumidores": s.Estado.Consumidores,
				},
				Timestamp: ts,
			})
			for _, cons := range s.Consumidores {
				ms = append(ms, metricas.Muestra{
					Medicion:  "jetstream_consumidor",
					Etiquetas: map[string]string{"stream": stream, "consumidor": cons.Nombre},
					Enteros: map[string]int64{
						"pendientes":    cons.Pendientes,
						"sin_confirmar": cons.SinConfirmar,
						"reentregados":  cons.Reentregados,
					},
					Timestamp: ts,
				})
			}
		}
	}
	return ms
}
