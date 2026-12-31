package main

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func TestContestaConLaDemora(t *testing.T) {
	srv := httptest.NewServer(rutas(50 * time.Millisecond))
	defer srv.Close()
	t0 := time.Now()
	resp, err := http.Post(srv.URL+"/lecturas", "application/json", strings.NewReader("{}"))
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if d := time.Since(t0); resp.StatusCode != http.StatusNoContent || d < 50*time.Millisecond {
		t.Fatalf("%d en %s", resp.StatusCode, d)
	}
}
