package main

import (
	"log"
	"sort"
	"strconv"
	"strings"
	"sync/atomic"

	"github.com/Mind-fever/Industrial-telemetry-data-pipeline/internal/metricas"
)

// tomador arma las muestras de la persistencia en cada toma y escribe el log
// con los mismos datos: un único resumen de latencia por período alimenta el
// log y la muestra, con el mismo timestamp (resumir vacía la ventana, así que
// se llama una sola vez por toma).
type tomador struct {
	arranque     int64 // instante de arranque del proceso, en ns
	tel, met     *contadores
	lat          *latencias
	monitoreo    *monitoreo
	noPublicadas func() uint64

	monitoreoFallido atomic.Uint64
	monitoreoCaido   bool // solo lo usa tomar, para registrar los cambios
}

// tomar devuelve las muestras del momento: los contadores de los dos
// consumidores (medición contadores, etiquetas componente y stream), la
// latencia por fuente con observaciones y el estado de NATS.
//
// Los contadores propios del proceso (metricas_no_publicadas y
// monitoreo_fallido) van solo en la muestra del stream de telemetría, para no
// contarlos dos veces; arranque va en las dos.
func (t *tomador) tomar(ts int64) []metricas.Muestra {
	tel := t.tel.enteros()
	tel["arranque"] = t.arranque
	tel["metricas_no_publicadas"] = metricas.Entero(t.noPublicadas())
	met := t.met.enteros()
	met["arranque"] = t.arranque

	resumen := t.lat.resumir()
	nats, err := t.monitoreo.muestras(ts)
	if err != nil {
		t.monitoreoFallido.Add(1)
		if !t.monitoreoCaido {
			t.monitoreoCaido = true
			log.Printf("%v (se registra solo el primer fallo hasta que vuelva a responder)", err)
		}
	} else if t.monitoreoCaido {
		t.monitoreoCaido = false
		log.Print("monitoreo de NATS: responde otra vez")
	}
	tel["monitoreo_fallido"] = metricas.Entero(t.monitoreoFallido.Load())

	log.Printf("telemetria: ts=%d %s", ts, texto(tel))
	log.Printf("metricas: ts=%d %s", ts, texto(met))
	for _, f := range fuentesOrdenadas(resumen) {
		log.Print(lineaDeLatencia(f, resumen[f], ts))
	}

	muestras := []metricas.Muestra{
		{Medicion: "contadores", Etiquetas: map[string]string{"componente": "persistencia", "stream": "telemetria"}, Enteros: tel, Timestamp: ts},
		{Medicion: "contadores", Etiquetas: map[string]string{"componente": "persistencia", "stream": "metricas"}, Enteros: met, Timestamp: ts},
	}
	muestras = append(muestras, muestrasDeLatencia(resumen, ts)...)
	return append(muestras, nats...)
}

// texto escribe los campos en orden alfabético, para el log.
func texto(campos map[string]int64) string {
	claves := make([]string, 0, len(campos))
	for k := range campos {
		claves = append(claves, k)
	}
	sort.Strings(claves)
	partes := make([]string, len(claves))
	for i, k := range claves {
		partes[i] = k + "=" + strconv.FormatInt(campos[k], 10)
	}
	return strings.Join(partes, " ")
}
