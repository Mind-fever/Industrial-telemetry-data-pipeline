package evento

import "testing"

// El identificador del ejemplo Modbus de A5, 5.6.
func TestIDDelEjemploDeA5(t *testing.T) {
	e := Evento{Fuente: "modbus-01", Activo: "horno-1", Variable: "temperatura", Unidad: "°C", Valor: 23.5, Timestamp: 1794830400000000000}
	if got, want := e.ID(), "modbus-01:horno-1:temperatura:1794830400000000000"; got != want {
		t.Fatalf("ID() = %q, se esperaba %q", got, want)
	}
}

// Dos mediciones de la misma variable separadas por 1 ns son dos eventos.
func TestUnNanosegundoDaOtraIdentidad(t *testing.T) {
	a := Evento{Fuente: "mqtt-01", Activo: "compresor-2", Variable: "presion", Timestamp: 1794830400250000000}
	b := a
	b.Timestamp++
	if a.ID() == b.ID() {
		t.Fatalf("misma identidad para timestamps distintos: %q", a.ID())
	}
}

// Mismo instante, distinta fuente, activo o variable: identidades distintas.
// La unidad y el valor no forman parte de la identidad.
func TestCamposDeLaIdentidad(t *testing.T) {
	base := Evento{Fuente: "f-1", Activo: "equipo-1", Variable: "temperatura", Unidad: "°C", Valor: 1, Timestamp: 5}
	otraFuente, otroActivo, otraVariable := base, base, base
	otraFuente.Fuente = "f-2"
	otroActivo.Activo = "equipo-2"
	otraVariable.Variable = "velocidad"
	for _, e := range []Evento{otraFuente, otroActivo, otraVariable} {
		if e.ID() == base.ID() {
			t.Errorf("%+v tiene la misma identidad que %+v", e, base)
		}
	}
	otroValor := base
	otroValor.Valor = 2
	if otroValor.ID() != base.ID() {
		t.Errorf("el valor no debería cambiar la identidad")
	}
}

// Con guion como separador, "a-b"+"c" y "a"+"b-c" darían el mismo texto. Con
// dos puntos no, porque ningún nombre válido los contiene.
func TestElSeparadorNoEsAmbiguo(t *testing.T) {
	a := Evento{Fuente: "f", Activo: "a-b", Variable: "c", Timestamp: 1}
	b := Evento{Fuente: "f", Activo: "a", Variable: "b-c", Timestamp: 1}
	if a.ID() == b.ID() {
		t.Fatalf("colisión: %q", a.ID())
	}
}

func TestNombreValido(t *testing.T) {
	for _, s := range []string{"temperatura", "horno-1", "en_marcha", "modbus-01"} {
		if !NombreValido(s) {
			t.Errorf("%q debería ser válido", s)
		}
	}
	for _, s := range []string{"", "Horno", "horno 1", "presión", "a:b", "a.b", "a,b", "a=b"} {
		if NombreValido(s) {
			t.Errorf("%q no debería ser válido", s)
		}
	}
}

// La barra invertida es el carácter de escape del formato de escritura de
// InfluxDB: al final de la unidad, pegada a la coma que sigue, rompería las
// etiquetas.
func TestUnidadConBarraInvertida(t *testing.T) {
	if err := ValidarUnidad(`°C\`); err == nil {
		t.Fatal(`se esperaba un error para la unidad °C\`)
	}
	if err := ValidarUnidad("N·m"); err != nil {
		t.Fatalf("N·m es válida: %v", err)
	}
}
