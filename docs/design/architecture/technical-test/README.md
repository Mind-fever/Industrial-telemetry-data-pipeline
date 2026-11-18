# Prueba técnica de viabilidad de los límites de recursos (A4, 4.7)

Prueba corta hecha el 12 y el 13/11/2026 para confirmar que los componentes de terceros del middleware arrancan y se sostienen con límites de memoria y CPU como los de 4.7. Es una prueba de viabilidad que informa el diseño (anteproyecto, Sección VII.A: "diseño arquitectónico apoyado en prototipado incremental"), no la evaluación de la Fase IV.

## Qué se ejecutó

- `docker-compose.yml`: NATS con JetStream, InfluxDB 1.x, Grafana y un simulador Modbus TCP mínimo, cada uno con su límite. Configuración: stream de telemetría en disco que borra cada mensaje al confirmarse y rechaza mensajes nuevos cuando se llena; memoria de JetStream fijada explícitamente; caché de InfluxDB reducida; límite de memoria del runtime de Go (`GOMEMLIMIT`) al 90 % del límite de cada contenedor, igual en todas las corridas.
- `holgado.yml`: misma configuración, pero con 512 MiB para NATS e InfluxDB (CPU sin cambios), para medir el pico sin que el límite lo recorte.
- `final.yml`: los límites finales de 4.7 (NATS 192 MiB / 0,5; InfluxDB 352 MiB / 0,5; Grafana 512 MiB / 1,0), con `GOMEMLIMIT` al 90 %, para confirmarlos. No se usa para dimensionar.
- `loadgen/`: herramienta de carga en Go (no es código del prototipo). Publica lecturas sintéticas en el stream, las consume y las escribe en InfluxDB confirmando cada una después de la escritura, sondea el simulador Modbus diez veces por segundo y consulta Grafana cada 5 s. En modo `lleno` llena un stream de 1 MiB sin consumidor para ver el rechazo.
- Series: en las corridas 1 a 3, el generador derivaba fuente (`seq%2`), equipo (`seq%50`) y variable (`seq%10`) del mismo contador, y como 2 y 10 dividen a 50 solo producía 50 combinaciones, no las 1000 del supuesto. Se corrigió (equipo `(seq/2)%50`, variable `(seq/100)%10`; es la versión de `loadgen/main.go` en esta carpeta) y las corridas 4 y 5 escribieron 1000 series, confirmadas con `SHOW SERIES EXACT CARDINALITY` (`corrida4/series.txt`, `corrida5/series.txt`). Las corridas anteriores se conservan, pero no se usan para dimensionar InfluxDB.
- Carga: 1000 msg/s durante 240 s, 5000 msg/s durante 120 s y 1000 msg/s durante 120 s. Los 1000 msg/s son un supuesto propio para la prueba (por ejemplo, 2 fuentes × 50 equipos × 10 variables a 1 Hz); A2 deja la cifra del sistema para la Fase III.

## Equipo y versiones

| Elemento | Valor |
|---|---|
| CPU del host | Intel Core i5-1345U (12 hilos) |
| RAM | 16 GB en el host; 7,6 GiB asignados a la VM de Docker |
| Entorno | Docker Desktop 27.5.1 sobre WSL2 (kernel 5.15.167.4), cgroup v1, amd64. No se emula ARM ni la frecuencia de un Cortex-A72 |
| NATS | 2.12.15, compilado con go1.25.12 (`nats:2.12-alpine`, sha256:b270f5e2428354c0335612694d7dd2fb588148e567a5757fdff325ef9c9332e6) |
| InfluxDB | 1.13.2 (`influxdb:1.13-alpine`, sha256:4c5a9e4c2178365839e41c9d11dccd9690615873ee289127a07297a09884e91a) |
| Grafana | 12.1.1 (`grafana/grafana-oss:12.1.1`, sha256:a1701c2180249361737a99a01bc770db39381640e4d631825d38ff4535efa47d) |
| Clientes Go | nats.go v1.47.0; simonvetter/modbus v1.6.3; Go 1.25 |

## Corridas

| Corrida | Límites | Archivos |
|---|---|---|
| 1 | NATS 128 MiB / 0,5 CPU; InfluxDB 192 MiB / 0,75; Grafana 512 MiB / 1,0; simulador 32 MiB / 0,125 | `corrida1/` |
| 2 | `holgado.yml` (NATS e InfluxDB 512 MiB) | `corrida2/` |
| 3 | igual que la 2, registrando además memoria del proceso y caché de archivos del cgroup | `corrida3/` |
| 4 | igual que la 3, con el generador corregido (1000 series) | `corrida4/` |
| 5 | `final.yml`, 1000 series; registra también Grafana y los límites efectivos (`limites.txt`) | `corrida5/` |

`stats.csv`: muestras de `docker stats` (memoria de trabajo = uso del cgroup menos la caché inactiva). `memstat.csv` (corrida 3): `rss` y `cache` de `memory.stat` del cgroup y `VmRSS` del proceso. `varz.csv` (corrida 2): memoria residente de NATS según `/varz`. `carga.log`: contadores de la herramienta cada 10 s. `estado.txt`: OOM y reinicios al terminar.

## Resultados

En las cinco corridas ningún contenedor fue terminado por falta de memoria ni se reinició, y no hubo errores de escritura en InfluxDB. En todas, lo publicado coincide con lo persistido. El denominador es lo que el cliente logró publicar: la herramienta de carga cuenta aparte, como `rechazados`, los intentos en que la llamada de publicación devolvió un error, y no los reintenta. Fueron 10, 0, 0, 12 y 8 en las corridas 1 a 5. La herramienta no guarda el texto de esos errores y los contenedores se borraron al terminar cada corrida, así que la causa no quedó registrada. No son los rechazos del stream lleno, que se prueban aparte en modo `lleno`. El stream de 1 MiB rechazó el mensaje 4425 con "maximum bytes exceeded".

Picos de memoria de trabajo (MiB) y de CPU (núcleos) por fase. "Nominal" = primera fase de 1000 msg/s; "ráfaga" = 5000 msg/s; "después" = segunda fase de 1000 msg/s. Las fases se alinean con las marcas `FASE` de `carga.log` (en UTC; `stats.csv` guarda la hora en segundos desde 1970). Intervalo entre muestras (mediana): 4 s en las corridas 1 y 3, 5 s en la 2 y 6 s en las 4 y 5 (rangos de 3 a 5 s en las corridas 1 y 3, de 5 a 14 s en la 4 y de 4 a 8 s en la 5).

La corrida 2 tiene discontinuidades en el registro: los reportes saltan de 07:01 a 09:40 y de ahí a 19:28 (`carga.log`), con huecos equivalentes en `stats.csv`. La causa no se determinó; probablemente fue una suspensión del equipo. Por eso la corrida 2 no se usa para dimensionar.

| Componente | Fase | Corrida 1 (50 series) | Corrida 2 (50 series) | Corrida 3 (50 series) | Corrida 4 (1000 series) |
|---|---|---|---|---|---|
| NATS | nominal | 96 / 0,15 | 75 / 0,18 | 76 / 0,13 | 110 / 0,37 |
| NATS | ráfaga | 126 / 0,52 (CPU en el límite) | 208 / 0,26 | 248 / 0,32 | 294 / 0,53 |
| NATS | después | 124 / 0,57 | 238 / 0,37 | 256 / 0,12 | 296 / 0,52 |
| InfluxDB | nominal | 56 / 0,03 | 57 / 0,04 | 63 / 0,03 | 90 / 0,25 |
| InfluxDB | ráfaga | 137 / 0,20 | 131 / 0,07 | 124 / 0,12 | 194 / 0,57 |
| InfluxDB | después | 156 / 0,14 | 162 / 0,24 | 155 / 0,11 | 215 / 0,61 |
| Grafana | toda la corrida | 119 / 0,04 | | | |
| Simulador Modbus | toda la corrida | 8 / 0,01 | | | |

Memoria del proceso (`rss` del cgroup) y caché de archivos (`cache`), en MiB:

| Componente | Fase | Corrida 3: proceso | Corrida 3: caché | Corrida 4: proceso | Corrida 4: caché |
|---|---|---|---|---|---|
| NATS | nominal | 67 | 2 | 88 | 24 |
| NATS | ráfaga | 235 | 9 | 261 | 29 |
| NATS | después | 244 | 2 | 262 | 24 |
| InfluxDB | nominal | 56 | 32 | 65 | 96 |
| InfluxDB | ráfaga | 99 | 11 | 131 | 107 |
| InfluxDB | después | 123 | 13 | 137 | 111 |

Corrida 5, con los límites finales (memoria de trabajo en MiB / CPU en núcleos):

| Componente | Límite | Nominal | Ráfaga | Después | Proceso máx. | Caché máx. |
|---|---|---|---|---|---|---|
| NATS | 192 MiB / 0,5 | 115 / 0,24 | 180 / 0,58 | 179 / 0,55 | 175 | 12 |
| InfluxDB | 352 MiB / 0,5 | 87 / 0,25 | 178 / 0,48 | 226 / 0,34 | 150 | 22 |
| Grafana | 512 MiB / 1,0 | 110 / 0,08 | 110 / 0,03 | 117 / 0,06 | | |

En la corrida 5 se publicaron y persistieron 945.292 mensajes, con 1000 series. Durante la ráfaga, NATS e InfluxDB quedaron en su tope de CPU y los mensajes pendientes en el stream llegaron a 42.469 al terminar la ráfaga; diez segundos después de volver a 1000 msg/s quedaban 960, y a los 40 s, 60 (`carga.log`, línea `REPORTE`, campo `pendientes`). El stream de 1 MiB volvió a rechazar con "maximum bytes exceeded". La corrida 5 confirma los límites; no se usó para recalcularlos.

Para el reparto de 4.7 se usa la memoria de trabajo y el pico más alto entre las corridas válidas: NATS a carga nominal, 110 MiB (corrida 4); InfluxDB en toda la corrida, 215 MiB (corrida 4). La corrida 5 también tiene 1000 series, pero solo confirma los límites.

Observaciones:

- NATS usa la memoria que se le permite: con 128 MiB se sostuvo en la ráfaga pegado al límite, con la CPU en su tope y hasta unos 69.000 mensajes pendientes, que al volver a 1000 msg/s bajaron a unos cientos en 30 segundos (403 a los 30 s; entre 400 y 1000 mientras siguió la carga, en el mismo rango que antes de la ráfaga, de 0 a 841). Con 512 MiB llegó a unos 245 a 262 MiB de proceso. A carga nominal usó entre 75 y 110 MiB según la corrida; el valor más alto es de la corrida 4. Con 50 series, la corrida con límite de 128 MiB usó más (96) que las holgadas (75 y 76); la causa de esa diferencia no se investigó.
- La memoria de InfluxDB creció durante toda la corrida (de unos 56 a 123 MiB de proceso), a medida que se acumulaban datos. Su comportamiento en corridas largas se mide en A13.
- La caché de archivos es chica frente a la memoria del proceso en NATS. En InfluxDB, con 1000 series, llegó a unos 110 MiB, cerca de la memoria del proceso.
- En la corrida 4, la CPU de InfluxDB llegó a 0,57 núcleos durante la ráfaga y a 0,61 unos 45 s después de terminada (0,25 a carga nominal).

## Qué no comprueba

Los componentes propios (adaptadores, núcleo, persistencia), porque todavía no existen; los cortes de la base; la latencia de ingesta; el porcentaje de mensajes persistidos. Eso corresponde a A12 y A13. Los mensajes escritos los generó un cliente de prueba, sin cortes, y no son un resultado de resiliencia. Los valores de CPU no se trasladan a un Cortex-A72.

## Cómo repetirla

```bash
docker compose build
docker compose up -d
docker compose --profile carga up loadgen
docker compose run --rm -e MODO=lleno loadgen
docker compose --profile carga down -v
```

Para la versión holgada, agregar `-f docker-compose.yml -f holgado.yml` a cada comando; para los límites finales, `-f docker-compose.yml -f final.yml`.
