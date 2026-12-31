package main

import (
	"maps"
	"testing"
)

// Sin instancia, las etiquetas son las de la tesis; con instancia, dos copias
// del núcleo no se mezclan en la misma serie.
func TestEtiquetaInstanciaEsOpcional(t *testing.T) {
	sin := muestraDeContadores(&contadores{}, "", 1, 0, 2).Etiquetas
	if !maps.Equal(sin, map[string]string{"componente": "nucleo"}) {
		t.Fatalf("sin instancia: %v", sin)
	}
	con := muestraDeContadores(&contadores{}, "0a1b2c3d4e5f", 1, 0, 2).Etiquetas
	if !maps.Equal(con, map[string]string{"componente": "nucleo", "instancia": "0a1b2c3d4e5f"}) {
		t.Fatalf("con instancia: %v", con)
	}
}
