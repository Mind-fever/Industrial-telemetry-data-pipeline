package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"time"

	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
)

// Las dos inserciones mandan el lote entero en una sola sentencia: entra todo
// o no entra nada. "on conflict do nothing" hace que una reentrega no duplique.
// Si llega otra vez la misma identidad con otro valor queda el primero (en
// InfluxDB queda el último): un evento ya guardado no se modifica.
//
// hora se calcula acá, a partir de ts_ns, y la tabla comprueba que coincidan.
const (
	insertarMediciones = `
insert into telemetria.mediciones (hora, ts_ns, fuente, activo, variable, unidad, valor)
select timestamptz 'epoch' + (t.ts_ns / 1000) * interval '1 microsecond', t.*
from unnest($1::bigint[], $2::text[], $3::text[], $4::text[], $5::text[], $6::float8[])
  as t(ts_ns, fuente, activo, variable, unidad, valor)
on conflict do nothing`

	insertarMetricas = `
insert into telemetria.metricas (ts_ns, medicion, etiquetas, campos)
select * from unnest($1::bigint[], $2::text[], $3::jsonb[], $4::jsonb[])
on conflict do nothing`
)

// escritorTimescale guarda la telemetría y las métricas en TimescaleDB.
type escritorTimescale struct {
	pool    *pgxpool.Pool
	timeout time.Duration
}

// nuevoEscritorTimescale prepara el pool sin conectarse. Son dos conexiones
// como máximo, una por cada stream que se consume.
func nuevoEscritorTimescale(url string, timeout time.Duration) (*escritorTimescale, error) {
	if url == "" {
		return nil, errors.New("falta TIMESCALE_URL")
	}
	cfg, err := pgxpool.ParseConfig(url)
	if err != nil {
		return nil, errors.New("TIMESCALE_URL no se puede interpretar") // sin el detalle: puede incluir la clave
	}
	cfg.MaxConns = 2
	pool, err := pgxpool.NewWithConfig(context.Background(), cfg)
	if err != nil {
		return nil, fmt.Errorf("pool de TimescaleDB: %w", err)
	}
	return &escritorTimescale{pool: pool, timeout: timeout}, nil
}

func (w *escritorTimescale) confirmacion() string { return "TimescaleDB confirmó la transacción" }

// escribir guarda un lote. Los lotes son de un solo stream: o son todos
// eventos o son todas muestras.
func (w *escritorTimescale) escribir(ps []pendiente) error {
	ctx, cancelar := context.WithTimeout(context.Background(), w.timeout)
	defer cancelar()
	sql, args, err := sentencia(ps)
	if err != nil {
		return err
	}
	if _, err := w.pool.Exec(ctx, sql, args...); err != nil {
		var pg *pgconn.PgError
		if errors.As(err, &pg) {
			return &errPostgres{pg}
		}
		return fmt.Errorf("escritura en TimescaleDB: %w", err)
	}
	return nil
}

// sentencia arma la inserción con una lista por columna.
func sentencia(ps []pendiente) (string, []any, error) {
	n := len(ps)
	ts := make([]int64, n)
	if ps[0].ev != nil {
		fuente, activo, variable, unidad := make([]string, n), make([]string, n), make([]string, n), make([]string, n)
		valor := make([]float64, n)
		for i, p := range ps {
			e := p.ev
			ts[i], fuente[i], activo[i], variable[i], unidad[i], valor[i] = e.Timestamp, e.Fuente, e.Activo, e.Variable, e.Unidad, e.Valor
		}
		return insertarMediciones, []any{ts, fuente, activo, variable, unidad, valor}, nil
	}
	medicion, etiquetas, campos := make([]string, n), make([]string, n), make([]string, n)
	for i, p := range ps {
		m := p.muestra
		todos := map[string]any{}
		for k, v := range m.Enteros {
			todos[k] = v
		}
		for k, v := range m.Reales {
			todos[k] = v
		}
		et, err := json.Marshal(m.Etiquetas)
		if err != nil {
			return "", nil, err
		}
		ca, err := json.Marshal(todos)
		if err != nil {
			return "", nil, err
		}
		if m.Etiquetas == nil {
			et = []byte("{}")
		}
		ts[i], medicion[i], etiquetas[i], campos[i] = m.Timestamp, m.Medicion, string(et), string(ca)
	}
	return insertarMetricas, []any{ts, medicion, etiquetas, campos}, nil
}

// errPostgres es un error que respondió la base. Las clases salen del SQLSTATE
// (PostgreSQL, Apéndice A), con el mismo criterio que con InfluxDB:
//
//   - 22 (dato inválido) y 23 (restricción violada): la culpa es de algún
//     evento del lote, así que conviene aislar uno por uno.
//   - 42 (tabla o permiso que falta): común a todo el lote, aislar repetiría la falla.
//   - El resto (apagado, sin espacio, bloqueo mutuo, sin conexiones): fallo común.
type errPostgres struct{ *pgconn.PgError }

func (e *errPostgres) Error() string {
	return fmt.Sprintf("TimescaleDB respondió %s: %s", e.Code, e.Message)
}

func (e *errPostgres) clase() clase {
	switch {
	case strings.HasPrefix(e.Code, "22"), strings.HasPrefix(e.Code, "23"):
		return rechazoParcial
	case strings.HasPrefix(e.Code, "42"):
		return rechazoGenerico
	default:
		return falloComun
	}
}
