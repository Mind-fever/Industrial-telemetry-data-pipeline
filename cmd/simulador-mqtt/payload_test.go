package main

import (
	"encoding/json"
	"testing"
	"time"
)

// Instante del ejemplo MQTT de A5, 5.6: 16/11/2026 12:00:00,250 UTC, que en
// Argentina son las 09:00:00,250.
var inicioPrueba = time.Date(2026, 11, 16, 12, 0, 0, 250_000_000, time.UTC)

// TestPayloadDelCompresor2 decodifica el JSON publicado y compara cada campo,
// su tipo y su valor en el instante inicial, cuando la onda vale cero.
func TestPayloadDelCompresor2(t *testing.T) {
	crudo, err := json.Marshal(mensajeDe(2, inicioPrueba, inicioPrueba))
	if err != nil {
		t.Fatal(err)
	}
	t.Logf("%s: %s", topic(2), crudo)

	var campos map[string]any
	if err := json.Unmarshal(crudo, &campos); err != nil {
		t.Fatal(err)
	}
	if len(campos) != 4 {
		t.Errorf("el payload tiene %d campos, quiero 4: %v", len(campos), campos)
	}

	ts, ok := campos["ts"].(string)
	if !ok || ts != "2026-11-16T09:00:00.250-03:00" {
		t.Errorf("ts = %#v, quiero el texto \"2026-11-16T09:00:00.250-03:00\"", campos["ts"])
	}
	if p, ok := campos["presion_bar"].(float64); !ok || p != 1.1 {
		t.Errorf("presion_bar = %#v, quiero el número 1.1", campos["presion_bar"])
	}
	if c, ok := campos["temperatura_c"].(float64); !ok || c != 42 {
		t.Errorf("temperatura_c = %#v, quiero el número 42", campos["temperatura_c"])
	}
	if m, ok := campos["en_marcha"].(bool); !ok || !m {
		t.Errorf("en_marcha = %#v, quiero el booleano true", campos["en_marcha"])
	}
}

func TestTimestampLlevaLaZonaYEsElMismoInstante(t *testing.T) {
	m := mensajeDe(1, inicioPrueba, inicioPrueba)
	leido, err := time.Parse(time.RFC3339Nano, m.Ts)
	if err != nil {
		t.Fatalf("el ts %q no es RFC 3339: %v", m.Ts, err)
	}
	if _, desfase := leido.Zone(); desfase != -3*60*60 {
		t.Errorf("diferencia con UTC de %d s, quiero -10800", desfase)
	}
	if !leido.Equal(inicioPrueba) {
		t.Errorf("el ts %s no es el instante %s", leido.UTC(), inicioPrueba)
	}
	if leido.UnixNano() != 1794830400250000000 {
		t.Errorf("en nanosegundos Unix da %d, quiero 1794830400250000000 (A5, 5.6)", leido.UnixNano())
	}
}

func TestCompresorSeDetieneCercaDelMinimo(t *testing.T) {
	// A tres cuartos del período la onda vale -1: base menos amplitud y parado.
	m := mensajeDe(1, inicioPrueba.Add(periodoOnda*3/4), inicioPrueba)
	if m.EnMarcha || m.PresionBar != 0.8 || m.TemperaturaC != 37 {
		t.Errorf("en el mínimo: %+v; quiero en_marcha false, 0.8 bar y 37 °C", m)
	}
}

func TestDiezTopicsDistintos(t *testing.T) {
	vistos := map[string]bool{}
	for n := 1; n <= compresores; n++ {
		vistos[topic(n)] = true
	}
	if len(vistos) != 10 || !vistos["planta/linea1/compresor-1"] || !vistos["planta/linea1/compresor-10"] {
		t.Errorf("topics: %v; quiero de compresor-1 a compresor-10", vistos)
	}
}
