# 002. Resultados: TimescaleDB alcanza

TimescaleDB cumplió las cuatro condiciones de la [spec](spec.md) en las tres corridas. No hubo corridas
inválidas ni repetidas. InfluxDB corrió una vez de cada una, como referencia. Medido la madrugada del
28/12/2026 entre las 03:31 y las 05:47, con las condiciones y los scripts de medición escritos antes;
`informe.py`, que solo arma las tablas, es posterior.

Versiones: TimescaleDB 2.32.3 sobre PostgreSQL 16 (compilación OSS) con pgvector 0.8.7; InfluxDB 1.13.2.


### Condición 1

| Base | Corrida | Esperados | Guardados | Faltan | Sobran | Cola, primeros 5 min | Cola, últimos 5 min | Cola máxima | Sin memoria | Cumple |
|---|---|---|---|---|---|---|---|---|---|---|
| timescale | 1 | 540000 | 540000 | 0 | 0 | 40.0 | 38 | 84 | no | sí |
| timescale | 2 | 540000 | 540000 | 0 | 0 | 35 | 36 | 73 | no | sí |
| timescale | 3 | 540000 | 540000 | 0 | 0 | 35.5 | 34.0 | 73 | no | sí |
| influx | 1 | 540000 | 540000 | 0 | 0 | 37.0 | 34.5 | 66 | no | sí |

### Condición 2

| Base | Corrida | Esperados | Guardados | Faltan | Sobran | Corte (s) | Cola máxima | Al día en (s) | Sin memoria | Cumple |
|---|---|---|---|---|---|---|---|---|---|---|
| timescale | 1 | 57600 | 57600 | 0 | 0 | 600.0 | 36107 | 4.8 | no | sí |
| timescale | 2 | 57600 | 57600 | 0 | 0 | 600.0 | 36176 | 5.8 | no | sí |
| timescale | 3 | 57600 | 57600 | 0 | 0 | 600.0 | 36177 | 5.8 | no | sí |
| influx | 1 | 57600 | 57600 | 0 | 0 | 600.0 | 36018 | 4.8 | no | sí |

### Condición 3

| Base | Corrida | Filas | p50 (s) | p95 (s) | Máximo (s) | Disco (MiB) | Tabla (MiB) | Sin memoria | Cumple |
|---|---|---|---|---|---|---|---|---|---|
| timescale | 1 | 7776000 | 0.22 | 0.35 | 0.395 | 2603 | 1542 | no | sí |
| timescale | 2 | 7776000 | 0.203 | 0.281 | 0.39 | 2603 | 1542 | no | sí |
| timescale | 3 | 7776000 | 0.216 | 0.3 | 0.43 | 2603 | 1542 | no | sí |
| influx | 1 | 7776000 | 0.065 | 0.095 | 0.115 | 61 | - | no | sí |

### Recursos (CPU mediana en % de un núcleo y memoria máxima)

- timescale, condición 1, corrida 1: generador 17 %, 16.24MiB; nats 17 %, 113.6MiB; nucleo 19 %, 11.73MiB; persistencia 8 %, 11.68MiB; timescaledb 2 %, 136.4MiB
- timescale, condición 2, corrida 1: generador 6 %, 12.29MiB; nats 5 %, 50.34MiB; nucleo 6 %, 11.72MiB; persistencia 1 %, 13.13MiB; timescaledb 1 %, 43.79MiB
- timescale, condición 1, corrida 2: generador 16 %, 18.99MiB; nats 17 %, 119.3MiB; nucleo 19 %, 10.62MiB; persistencia 8 %, 11.79MiB; timescaledb 2 %, 136.1MiB
- timescale, condición 2, corrida 2: generador 6 %, 13.77MiB; nats 5 %, 53.71MiB; nucleo 6 %, 10.79MiB; persistencia 0 %, 12.46MiB; timescaledb 1 %, 46.51MiB
- timescale, condición 1, corrida 3: generador 16 %, 14.61MiB; nats 16 %, 119.9MiB; nucleo 18 %, 11.69MiB; persistencia 8 %, 11.81MiB; timescaledb 2 %, 134.2MiB
- timescale, condición 2, corrida 3: generador 6 %, 11.64MiB; nats 5 %, 48.29MiB; nucleo 6 %, 11.21MiB; persistencia 1 %, 12.2MiB; timescaledb 1 %, 44.11MiB
- influx, condición 1, corrida 1: generador 16 %, 18.16MiB; influxdb 1 %, 73.25MiB; nats 16 %, 109.8MiB; nucleo 18 %, 11.16MiB; persistencia 8 %, 12.91MiB
- influx, condición 2, corrida 1: generador 4 %, 11.34MiB; influxdb 1 %, 36.36MiB; nats 4 %, 50.49MiB; nucleo 4 %, 8.723MiB; persistencia 1 %, 12.88MiB

### Condición 4

| Corrida | Extensiones | Licencia activa | Búsqueda de vectores durante la carga | Cumple |
|---|---|---|---|---|
| 1 | timescaledb 2.32.3 y vector 0.8.7 | `apache` | correcta, 5,4 ms | sí |
| 2 | timescaledb 2.32.3 y vector 0.8.7 | `apache` | correcta, 5,7 ms | sí |
| 3 | timescaledb 2.32.3 y vector 0.8.7 | `apache` | correcta, 6,8 ms | sí |

Licencias, leídas en el repositorio de cada proyecto, en la etiqueta de esa versión: el código de TimescaleDB fuera
de la carpeta `tsl` es Apache 2.0 ([LICENSE](https://github.com/timescale/timescaledb/blob/2.32.3/LICENSE));
pgvector usa la licencia de PostgreSQL ([LICENSE](https://github.com/pgvector/pgvector/blob/v0.8.7/LICENSE)).
Las dos permiten el uso y la redistribución. La imagen usada es la compilación sin la parte `tsl`.

## Lo que juega en contra de TimescaleDB

- **Ocupa mucho más.** 30 días de un equipo con tres variables: 2.603 MiB en disco (1.542 de tabla e índice; el
  resto, que no se midió por separado, sería sobre todo WAL) contra 61 MiB de InfluxDB. Son unos 51 MiB de tabla por día y por equipo.
- **La compresión no está en la edición Apache.** Es parte de `tsl`, con la Timescale License. Tampoco
  están las políticas automáticas de retención ni los resúmenes continuos: habría que borrar particiones (`drop_chunks` sí está en la parte Apache) y
  calcular resúmenes con una tarea propia, que no se probó.
- **Deja errores de licencia al inicializar.** El log muestra `function "alter_job" is not supported under the
  current "apache" license` al crear la base, antes de la carga. No afectó las mediciones.
- **Resume más lento**: p95 de 0,28 a 0,35 s contra 0,095 s. Está dentro del límite de 1 s, no es mejor.

La razón para elegirla no es el rendimiento: es tener telemetría, órdenes y manuales en una sola base y con SQL.

## Qué carga se usó y qué quedó sin medir

Un generador en Go mandó lecturas por HTTP al núcleo, con 600 series (condición 1) y 60 (condición 2) a una
medición por segundo. Se midieron núcleo, NATS, persistencia y base.

El generador entregó todo en todas las corridas, con un atraso máximo de 13 ms. En la corrida 2 de la
condición 1 de TimescaleDB hubo un reintento, sin pérdida ni duplicados; no se
sabe la causa, porque el generador cuenta los reintentos pero no guarda el motivo.

No se midió:

- los simuladores, Mosquitto, los adaptadores Modbus y MQTT y su buffer, a 600 eventos por segundo;
- consultas y escritura pesada a la vez: la condición 3 se midió sin carga;
- la consulta con muchos equipos guardados: había uno solo;
- la primera lectura desde el disco frío: se reinició la base, pero no se vació la memoria caché del sistema
  operativo. Con mucho más historial que memoria, los tiempos pueden ser peores;
- 100 consultas distintas: con la semilla fija son 58 combinaciones de día y variable, y las repetidas pueden
  encontrar datos en memoria;
- el espacio con datos reales: los de la condición 3 son una onda sintética a intervalos exactos, y cuánto
  comprime InfluxDB depende de los datos;
- pgvector con volumen real ni con índice: eran 200 vectores;
- más de 15 minutos seguidos de carga, ni otra máquina: todo corrió en esta PC, con el generador al lado;
- un corte sin aviso: la base se detuvo con `docker stop`, que la deja cerrar bien.

## Cómo repetirlo

Unas 2 h 15 min, sin nada más corriendo: `sh ensayos/base-de-datos/todas.sh`. Una sola corrida:
`python ensayos/base-de-datos/ensayo.py --base timescale --condicion 3 --corrida 1`. Las tablas salen de
`python ensayos/base-de-datos/informe.py`, que lee `resultados/*/resumen.json`.
