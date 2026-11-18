package main

import (
	"strings"
	"testing"
	"time"

	"github.com/Mind-fever/Industrial-telemetry-data-pipeline/internal/lectura"
)

const topicPrueba = "planta/linea1/compresor-2"

// configDe arma una configuración de prueba con los campos esperados indicados.
func configDe(formato string, campos ...string) configuracion {
	cfg := configuracion{Fuente: "mqtt-01", Campos: campos}
	cfg.Timestamp.Formato = formato
	if formato != formatoNinguno {
		cfg.Timestamp.Campo = "ts"
	}
	return cfg
}

var recepcionPrueba = time.Date(2026, 11, 16, 12, 0, 5, 0, time.UTC)

// porOrigen indexa las lecturas por origen para compararlas sin depender del orden.
func porOrigen(ls []lectura.Lectura) map[string]lectura.Lectura {
	m := map[string]lectura.Lectura{}
	for _, l := range ls {
		m[l.Origen] = l
	}
	return m
}

func TestEjemploDeA5(t *testing.T) {
	cfg := configDe(formatoRFC3339, "presion_bar", "en_marcha")
	payload := `{"ts":"2026-11-16T09:00:00.250-03:00","presion_bar":1.25,"en_marcha":true}`

	lecturas, rechazos := decodificar(cfg, topicPrueba, []byte(payload), recepcionPrueba)

	if len(rechazos) != 0 || len(lecturas) != 2 {
		t.Fatalf("%d lecturas y %d rechazos (%v); quiero 2 y 0", len(lecturas), len(rechazos), rechazos)
	}
	m := porOrigen(lecturas)
	presion := m["planta/linea1/compresor-2:presion_bar"]
	quiero := lectura.Lectura{Fuente: "mqtt-01", Origen: "planta/linea1/compresor-2:presion_bar",
		Valor: 1.25, Timestamp: 1794830400250000000}
	if presion != quiero {
		t.Errorf("presión: %+v\nquiero:   %+v", presion, quiero)
	}
	if marcha := m["planta/linea1/compresor-2:en_marcha"]; marcha.Valor != 1 || marcha.Timestamp != quiero.Timestamp {
		t.Errorf("en_marcha: %+v; quiero valor 1 con el mismo timestamp", marcha)
	}
}

// TestTimestampInvalidoRechazaTodo es la prueba controlada del caso inválido:
// timestamp sin zona y dos campos de medición dan cero lecturas y dos rechazos.
func TestTimestampInvalidoRechazaTodo(t *testing.T) {
	cfg := configDe(formatoRFC3339, "presion_bar", "en_marcha")
	payload := `{"ts":"2026-11-16 09:00","presion_bar":1.25,"en_marcha":true}`

	lecturas, rechazos := decodificar(cfg, topicPrueba, []byte(payload), recepcionPrueba)

	if len(lecturas) != 0 || len(rechazos) != 2 {
		t.Fatalf("%d lecturas y %d rechazos; quiero 0 y 2", len(lecturas), len(rechazos))
	}
	for _, r := range rechazos {
		if !strings.Contains(r.Motivo, "timestamp inválido") {
			t.Errorf("%s rechazado por %q; quiero que el motivo sea el timestamp", r.Campo, r.Motivo)
		}
	}
}

func TestCampoExtraSaleComoLectura(t *testing.T) {
	cfg := configDe(formatoRFC3339, "presion_bar", "temperatura_c", "en_marcha")
	payload := `{"ts":"2026-11-16T09:00:00.250-03:00","presion_bar":1.25,"temperatura_c":42,"en_marcha":false,"caudal_m3h":7.5}`

	lecturas, rechazos := decodificar(cfg, topicPrueba, []byte(payload), recepcionPrueba)

	if len(lecturas) != 4 || len(rechazos) != 0 {
		t.Fatalf("%d lecturas y %d rechazos; quiero 4 y 0", len(lecturas), len(rechazos))
	}
	// El núcleo decide con su mapeo si acepta este origen (A9).
	extra, ok := porOrigen(lecturas)["planta/linea1/compresor-2:caudal_m3h"]
	if !ok || extra.Valor != 7.5 || extra.Timestamp != 1794830400250000000 {
		t.Errorf("cuarta lectura %+v; quiero origen ...:caudal_m3h, valor 7.5", extra)
	}
}

func TestTimestampInvalidoConCampoExtraRechazaLosCuatro(t *testing.T) {
	cfg := configDe(formatoRFC3339, "presion_bar", "temperatura_c", "en_marcha")
	payload := `{"ts":"ayer","presion_bar":1.25,"temperatura_c":42,"en_marcha":true,"caudal_m3h":7.5}`

	lecturas, rechazos := decodificar(cfg, topicPrueba, []byte(payload), recepcionPrueba)

	if len(lecturas) != 0 || len(rechazos) != 4 {
		t.Errorf("%d lecturas y %d rechazos; quiero 0 y 4", len(lecturas), len(rechazos))
	}
}

func TestJSONIlegibleRechazaLosEsperados(t *testing.T) {
	cfg := configDe(formatoRFC3339, "presion_bar", "temperatura_c", "en_marcha")
	for _, payload := range []string{`{"ts":`, `null`, `[1,2]`, `{"ts":"2026-11-16T09:00:00Z"} basura`} {
		lecturas, rechazos := decodificar(cfg, topicPrueba, []byte(payload), recepcionPrueba)
		if len(lecturas) != 0 || len(rechazos) != 3 || !strings.Contains(rechazos[0].Motivo, "JSON ilegible") {
			t.Errorf("%s: %d lecturas, %d rechazos (%v); quiero 0 y 3 por JSON ilegible", payload, len(lecturas), len(rechazos), rechazos)
		}
	}
}

func TestCampoFaltanteOInvalidoSeRechazaSolo(t *testing.T) {
	cfg := configDe(formatoRFC3339, "presion_bar", "temperatura_c", "en_marcha")
	payload := `{"ts":"2026-11-16T12:00:00Z","presion_bar":1.25,"en_marcha":"si"}`

	lecturas, rechazos := decodificar(cfg, topicPrueba, []byte(payload), recepcionPrueba)

	// presion_bar sale; temperatura_c falta y en_marcha es texto.
	if len(lecturas) != 1 || len(rechazos) != 2 {
		t.Fatalf("%d lecturas y %d rechazos (%v); quiero 1 y 2", len(lecturas), len(rechazos), rechazos)
	}
	motivos := map[string]string{}
	for _, r := range rechazos {
		motivos[r.Campo] = r.Motivo
	}
	if motivos["temperatura_c"] != "falta el campo" || !strings.Contains(motivos["en_marcha"], "no es número ni booleano") {
		t.Errorf("motivos %v", motivos)
	}
}

func TestRFC3339FueraDeLoAdmitido(t *testing.T) {
	cfg := configDe(formatoRFC3339, "presion_bar", "en_marcha")
	casos := map[string]string{
		"sin zona horaria":          "2026-11-16T09:00:00.250",
		"diez decimales":            "2026-11-16T09:00:00.1234567891-03:00",
		"fuera de int64 (año 2300)": "2300-01-01T00:00:00Z",
		"antes de 1677":             "1600-01-01T00:00:00Z",
		"número en lugar de texto":  "",
		// Formas que time.Parse de Go acepta y RFC 3339 no admite.
		"coma con diez decimales": "2026-11-16T09:00:00,1234567891-03:00",
		"zona +24:00":             "2026-11-16T09:00:00+24:00",
		"zona +03:60":             "2026-11-16T09:00:00+03:60",
	}
	for nombre, ts := range casos {
		payload := `{"ts":"` + ts + `","presion_bar":1.25,"en_marcha":true}`
		if ts == "" {
			payload = `{"ts":1794830400,"presion_bar":1.25,"en_marcha":true}`
		}
		lecturas, rechazos := decodificar(cfg, topicPrueba, []byte(payload), recepcionPrueba)
		if len(lecturas) != 0 || len(rechazos) != 2 {
			t.Errorf("%s: %d lecturas y %d rechazos; quiero 0 y 2", nombre, len(lecturas), len(rechazos))
		}
	}
}

func TestNueveDecimalesSeConservan(t *testing.T) {
	cfg := configDe(formatoRFC3339, "presion_bar")
	// Dos mediciones separadas por 1 ns conservan timestamps distintos.
	a, _ := decodificar(cfg, topicPrueba, []byte(`{"ts":"2026-11-16T12:00:00.000000001Z","presion_bar":1}`), recepcionPrueba)
	b, _ := decodificar(cfg, topicPrueba, []byte(`{"ts":"2026-11-16T12:00:00.000000002Z","presion_bar":1}`), recepcionPrueba)
	if len(a) != 1 || len(b) != 1 || b[0].Timestamp-a[0].Timestamp != 1 {
		t.Errorf("timestamps %v y %v; quiero 1 ns de diferencia", a, b)
	}
}

func TestFormatosUnix(t *testing.T) {
	casos := []struct {
		formato, ts string
		quiero      int64
		valido      bool
	}{
		{formatoUnixS, "1794830400", 1794830400000000000, true},
		{formatoUnixMs, "1794830400250", 1794830400250000000, true},
		{formatoUnixNs, "1794830400250000001", 1794830400250000001, true},
		{formatoUnixS, "1794830400.25", 0, false},         // decimales: no se pasa por float64
		{formatoUnixS, "1.7948304e9", 0, false},           // exponente
		{formatoUnixS, "9300000000000", 0, false},         // desborda en nanosegundos
		{formatoUnixNs, "99999999999999999999", 0, false}, // no entra en int64
		{formatoUnixS, `"1794830400"`, 0, false},          // texto en lugar de número
	}
	for _, c := range casos {
		cfg := configDe(c.formato, "presion_bar")
		payload := `{"ts":` + c.ts + `,"presion_bar":1.25}`
		lecturas, rechazos := decodificar(cfg, topicPrueba, []byte(payload), recepcionPrueba)
		if c.valido {
			if len(lecturas) != 1 || lecturas[0].Timestamp != c.quiero {
				t.Errorf("%s %s: %v %v; quiero timestamp %d", c.formato, c.ts, lecturas, rechazos, c.quiero)
			}
		} else if len(lecturas) != 0 || len(rechazos) != 1 {
			t.Errorf("%s %s: %d lecturas; quiero el rechazo", c.formato, c.ts, len(lecturas))
		}
	}
}

func TestSinTimestampUsaLaHoraDeRecepcion(t *testing.T) {
	cfg := configDe(formatoNinguno, "presion_bar")
	lecturas, _ := decodificar(cfg, topicPrueba, []byte(`{"presion_bar":1.25}`), recepcionPrueba)
	if len(lecturas) != 1 || lecturas[0].Timestamp != recepcionPrueba.UnixNano() {
		t.Errorf("lecturas %v; quiero el timestamp de recepción %d", lecturas, recepcionPrueba.UnixNano())
	}
}
