#!/bin/sh
# Esquema de la v2. Lo corre la imagen una sola vez, con el volumen vacío.
# Dos roles: "persistencia" solo inserta y "agent_ro" solo lee (Arquitectura, regla 3).
set -eu
psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -v clave="$PERSISTENCIA_CLAVE" <<'SQL'
create extension if not exists timescaledb;
create extension if not exists vector;  -- manuales del agente, en la misma base

-- Esquema propio: los permisos del agente sobre "public" no lo alcanzan, y su
-- validador de SQL no acepta tablas con esquema. A las mediciones se llega
-- solo por la herramienta de telemetría.
create schema telemetria;

create table telemetria.mediciones (
    hora     timestamptz      not null,  -- microsegundos: es la columna de partición
    ts_ns    bigint           not null,  -- hora original en nanosegundos: es la que manda
    fuente   text             not null,
    activo   text             not null,
    variable text             not null,
    unidad   text             not null,
    valor    double precision not null,
    -- La identidad es (fuente, activo, variable, ts_ns). TimescaleDB exige que la
    -- clave incluya la partición; como hora sale de ts_ns, sumarla no cambia qué
    -- se considera repetido, y la restricción de abajo lo garantiza.
    primary key (activo, variable, ts_ns, fuente, hora),
    constraint hora_sale_de_ts_ns
        check (hora = timestamptz 'epoch' + (ts_ns / 1000) * interval '1 microsecond')
);
select create_hypertable('telemetria.mediciones', by_range('hora', interval '1 day'),
                         create_default_indexes => false);

create table telemetria.metricas (
    ts_ns     bigint not null,
    medicion  text   not null,
    etiquetas jsonb  not null,
    campos    jsonb  not null,
    primary key (ts_ns, medicion, etiquetas)
);

create role persistencia login password :'clave';
grant usage on schema telemetria to persistencia;
grant insert on telemetria.mediciones, telemetria.metricas to persistencia;

-- Sin login: la clave la pone scripts/setup_db.py del agente.
create role agent_ro nologin;
grant usage on schema telemetria to agent_ro;
grant select on telemetria.mediciones to agent_ro;
SQL
