# Entorno contenerizado (`deployments/`)

## Estado actual

**Qué es:** el prototipo completo, declarado en `docker-compose.yml` (raíz del repositorio), y la configuración de los servicios de terceros. Son once servicios en una sola red: el middleware (dos adaptadores, núcleo, persistencia, NATS JetStream e InfluxDB), Grafana, el entorno simulado (Mosquitto y los dos simuladores) y `nats-box`. Esta carpeta guarda la configuración de cada servicio de terceros y los tableros de Grafana.

| Servicio | Rol | Imagen | Memoria | CPU | GOMEMLIMIT |
|---|---|---|---|---|---|
| `nats` | Middleware: NATS JetStream | `nats:2.12.15-alpine` | 192 MiB | 0,5 | 172 MiB |
| `influxdb` | Middleware: InfluxDB 1.x | `influxdb:1.13.2-alpine` | 352 MiB | 0,5 | 316 MiB |
| `nucleo` | Middleware: procesador central | Propia (`Dockerfile`) | 32 MiB | 0,25 | 28 MiB |
| `persistencia` | Middleware: persistencia y métricas | Propia | 32 MiB | 0,25 | 28 MiB |
| `adaptador-modbus` | Middleware: adaptador de la fuente Modbus | Propia | 32 MiB | 0,25 | 28 MiB |
| `adaptador-mqtt` | Middleware: adaptador de la fuente MQTT | Propia | 32 MiB | 0,25 | 28 MiB |
| `grafana` | Visualización, fuera del camino del dato | `grafana/grafana-oss:12.1.1` | 512 MiB | 1,0 | 460 MiB |
| `mosquitto` | Entorno simulado: broker MQTT | `eclipse-mosquitto:2.1.4-alpine` | sin límite | sin límite | no corresponde |
| `simulador-modbus` | Entorno simulado: fuente Modbus TCP | Propia | sin límite | sin límite | no corresponde |
| `simulador-mqtt` | Entorno simulado: fuente MQTT | Propia | sin límite | sin límite | no corresponde |
| `nats-box` | Verificación: cliente de NATS, perfil `verificacion` | `natsio/nats-box:0.20.1` | sin límite | sin límite | no corresponde |

`nats-box` es un cliente de NATS para verificaciones, excluido del arranque normal: está en el perfil `verificacion` y no arranca con `up`. Se invoca con `docker compose run --rm nats-box` y se usa para inspeccionar los streams y para publicar eventos de ensayo (`../cmd/persistencia/README.md`).

**Versiones:** cada imagen de terceros se fija por etiqueta exacta y por digest, así que una actualización publicada después no cambia lo que corre. NATS, InfluxDB y Grafana son las mismas imágenes que midió la prueba de viabilidad de A4 (`docs/design/architecture/technical-test/`). Cambiarlas invalidaría la medición sobre la que se armó el presupuesto. Para Mosquitto, que A4 no midió, se tomó la última versión publicada de la rama 2.1. Mosquitto es compatible con MQTT 5.0 (A3, 3.7). Las imágenes propias salen del `Dockerfile` de la raíz, que compila con `golang:1.27.4-alpine` y ejecuta sobre `alpine:3.24.4`, las dos fijadas por digest. El argumento `COMPONENTE` elige la carpeta de `cmd/`.

**Límites:** son los de A4, 4.7. Mosquitto, los simuladores y `nats-box` no tienen límite porque están fuera del middleware y del presupuesto (A6, 6.6). En los servicios con límite, el límite de swap es igual al de memoria, y así el contenedor no puede usar swap. Sin ese ajuste, Docker deja usar tanto swap como memoria si el host tiene swap. Con él, un contenedor que pasa su límite se corta por falta de memoria en lugar de seguir funcionando sobre el disco sin que se vea.

**GOMEMLIMIT:** está al 90 % del límite de memoria en los contenedores con límite escritos en Go, para que el recolector de basura trabaje antes de llegar al tope. Mosquitto está escrito en C.

**CPU:** Docker aplica una cuota de tiempo de CPU de 0,5 núcleos a NATS y a InfluxDB, de 0,25 a cada componente propio y de 1 núcleo a Grafana. La prueba de A4 registró las cuotas de los servicios de terceros (`docs/design/architecture/technical-test/corrida5/limites.txt`).

**NATS:** JetStream guarda los streams en disco (A4, 4.6), con un tope de 16 MB para el almacén en memoria y de 1 GB para el de disco, los mismos de la prueba de A4. Los streams no se crean acá: el de telemetría lo crea el núcleo al arrancar y el de métricas, la persistencia. Sus capacidades se fijan en `docker-compose.yml` con `TELEMETRIA_MAX_BYTES` (64 MiB por defecto) y `METRICAS_MAX_BYTES` (16 MiB), dimensionadas en A10 (`scripts/README.md`). El monitoreo HTTP queda habilitado para /varz y /jsz (A4, 4.8).

**InfluxDB:** la base se llama `middleware`, para no confundirla con la medición `telemetria` de A5, 5.5. La caché de escritura baja a 64 MB por shard (por defecto es 1 GB), como en la prueba de A4. El tope del contenedor sigue siendo 352 MiB. El índice queda en memoria, que es el valor por defecto de esta versión. El reporte de uso al fabricante y el log de cada petición HTTP están apagados.

**Grafana:** el origen de datos InfluxDB se configura por archivo (`grafana/provisioning/`), sin pasos a mano. No tiene volumen propio porque los tableros también son archivos (`grafana/README.md`), y el de salud es la página de inicio. El envío de estadísticas de uso está apagado.

**Mosquitto:** un listener MQTT con acceso anónimo. Sin un listener declarado, Mosquitto solo acepta conexiones de la propia máquina, y con un listener declarado el acceso anónimo viene apagado, así que hay que habilitarlo. La autenticación robusta queda excluida por la Sección VIII.B.

**Componentes propios:** el núcleo lee los mapeos de `config/mapeos/` y cada adaptador, su configuración de `config/adaptadores/`, montados en solo lectura. La capacidad del buffer de los adaptadores se fija con `CAPACIDAD_BUFFER` (10.000 por defecto).

**Red y volúmenes:** hay una sola red para todos los contenedores (A6, 6.6) y dos volúmenes, uno para los datos de NATS y otro para los de InfluxDB. Hacia la estación se publican Grafana (3000), el monitoreo de NATS (8222), InfluxDB (8086) y el núcleo (8090, que adentro de la red es `nucleo:8080`; en la estación 8080 lo ocupa otro programa), para poder verificar e inyectar lecturas desde la misma máquina. Los cuatro puertos se publican solo en 127.0.0.1. Los contenedores conservan salida externa, aunque el prototipo no la necesita.

**Salud y orden de arranque:** NATS, InfluxDB, Grafana, Mosquitto, el simulador Modbus, el núcleo y la persistencia tienen una comprobación de salud. Grafana espera a InfluxDB; el núcleo, a NATS; la persistencia, al núcleo (que crea el stream antes de abrir HTTP); el adaptador Modbus, a su simulador; y el adaptador y el simulador MQTT, a Mosquitto. La persistencia no espera a InfluxDB, porque tiene que seguir corriendo durante un corte de la base, y los adaptadores no esperan al núcleo ni a NATS: si el núcleo no está, el buffer retiene las lecturas.

**Archivos:**

| Archivo | Contenido |
|---|---|
| `../docker-compose.yml` | Servicios, imágenes, límites, red y volúmenes |
| `../Dockerfile` | Imagen de los componentes propios y de los simuladores |
| `nats/nats.conf` | JetStream en disco, topes de almacenamiento, monitoreo HTTP |
| `mosquitto/mosquitto.conf` | Listener MQTT y acceso anónimo |
| `grafana/provisioning/datasources/influxdb.yaml` | Origen de datos InfluxDB, base `middleware` |
| `grafana/provisioning/dashboards/` | Tableros de salud y de telemetría (A10, paso 3) |
| `../config/mapeos/`, `../config/adaptadores/` | Mapeos por fuente y configuración de cada adaptador |

La configuración de InfluxDB va como variables de entorno en `docker-compose.yml`, porque son pocos valores y no hace falta un archivo propio. El README de los tableros está en `grafana/README.md`.

**Cómo se levanta:** con Docker Desktop abierto, desde la raíz del repositorio:

```powershell
docker compose up -d --build --wait
```

`--build` solicita construir las imágenes locales de los componentes propios y los simuladores. Docker puede reutilizar las capas en caché. `--wait` vuelve cuando los servicios con comprobación de salud están sanos y los demás, en marcha. Para detener el entorno conservando los datos:

```powershell
docker compose down
```

`docker compose down -v` borra también los volúmenes. Los ensayos usan proyectos Compose separados del entorno principal. El README de cada ensayo, en `docs/validation/`, indica cómo se preparó el despliegue y qué corridas lo compartieron.

**Cómo se verifica:** las verificaciones 1 a 7 del registro se corrieron el 17/11/2026, cuando el entorno tenía solo los cuatro servicios de terceros, y comprueban esos servicios:
- **1 y 2:** se comprobó el arranque de los cuatro servicios y se verificaron los límites configurados para NATS, InfluxDB y Grafana.
- **3:** NATS responde y JetStream está activo con la configuración esperada (versión 2.12.15, 16 MB para el almacén en memoria, 1 GB para el de disco y el almacén en `/data/jetstream`).
- **4 y 5:** InfluxDB responde y tiene la base `middleware`, y Grafana la consulta.
- **6:** Mosquitto entrega un mensaje MQTT 5.0.
- **7:** un punto de InfluxDB sobrevive a un reinicio del entorno con el mismo valor y el mismo timestamp, y el volumen de NATS está montado. Que JetStream conserve los mensajes se prueba en A10 (`../cmd/persistencia/README.md`, verificación 8).

Los componentes que tienen README de verificación son el núcleo (`../cmd/nucleo/README.md`), la persistencia (`../cmd/persistencia/README.md`) y los tableros (`grafana/README.md`). Los adaptadores y los simuladores no tienen README propio.

**Límites conocidos:**
- Las verificaciones 1 a 7 son anteriores a los componentes propios y a los simuladores, que se sumaron en A8 a A10.
- Mosquitto acepta conexiones anónimas (la autenticación robusta queda excluida por la Sección VIII.B), y los contenedores conservan salida externa.
- Los puertos son fijos en la estación: un ensayo y el entorno principal no pueden estar levantados a la vez.

## Registro de verificación

Lo que sigue es el registro de la configuración del entorno y de su verificación, con las fechas y los resultados de cada corrida.

### A7. Configuración del entorno contenerizado

Esta actividad deja levantados los contenedores de terceros del prototipo: NATS JetStream, InfluxDB y Grafana, que forman parte del middleware o lo acompañan, y Mosquitto, que pertenece al entorno simulado. Los componentes propios (adaptadores, núcleo y persistencia) y los simuladores se suman en A8 a A10. Todo está declarado en `docker-compose.yml`, en la raíz del repositorio. Esta carpeta guarda la configuración de cada servicio.

#### Qué se decidió

**Versiones:** cada imagen se fija por etiqueta exacta y por digest, así que una actualización publicada después no cambia lo que corre. NATS, InfluxDB y Grafana son las mismas imágenes que midió la prueba de viabilidad de A4 (`docs/design/architecture/technical-test/`). Cambiarlas invalidaría la medición sobre la que se armó el presupuesto. Para Mosquitto, que A4 no midió, se tomó la última versión publicada de la rama 2.1. Mosquitto es compatible con MQTT 5.0 (A3, 3.7).

| Servicio | Imagen | Memoria | CPU | GOMEMLIMIT |
|---|---|---|---|---|
| NATS JetStream | `nats:2.12.15-alpine` | 192 MiB | 0,5 | 172 MiB |
| InfluxDB 1.x | `influxdb:1.13.2-alpine` | 352 MiB | 0,5 | 316 MiB |
| Grafana OSS | `grafana/grafana-oss:12.1.1` | 512 MiB | 1,0 | 460 MiB |
| Mosquitto | `eclipse-mosquitto:2.1.4-alpine` | sin límite | sin límite | no corresponde |

**Límites:** son los de A4, 4.7. Mosquitto no tiene límite porque está fuera del middleware y del presupuesto (A6, 6.6). El límite de swap es igual al de memoria, y así el contenedor no puede usar swap. Sin ese ajuste, Docker deja usar tanto swap como memoria si el host tiene swap. Con él, un contenedor que pasa su límite se corta por falta de memoria en lugar de seguir funcionando sobre el disco sin que se vea.

**GOMEMLIMIT:** está al 90 % del límite de memoria en los tres contenedores escritos en Go, para que el recolector de basura trabaje antes de llegar al tope. Mosquitto está escrito en C.

**CPU:** Docker aplica una cuota de tiempo de CPU de 0,5 núcleos a NATS y a InfluxDB y de 1 núcleo a Grafana. La prueba de A4 registró esas mismas cuotas (`docs/design/architecture/technical-test/corrida5/limites.txt`).

**NATS:** JetStream guarda los streams en disco (A4, 4.6), con un tope de 16 MB para el almacén en memoria y de 1 GB para el de disco, los mismos de la prueba de A4. Los streams no se crean acá: el de telemetría lo crea el núcleo al arrancar (A9) y el de métricas, A10. El tamaño definitivo de los dos depende de la tasa de mensajes y del corte más largo que ensaye A12, y lo fija A10. El monitoreo HTTP queda habilitado para /varz y /jsz (A4, 4.8).

**InfluxDB:** la base se llama `middleware`, para no confundirla con la medición `telemetria` de A5, 5.5. La caché de escritura baja a 64 MB por shard (por defecto es 1 GB), como en la prueba de A4. El tope del contenedor sigue siendo 352 MiB. El índice queda en memoria, que es el valor por defecto de esta versión. El reporte de uso al fabricante y el log de cada petición HTTP están apagados.

**Grafana:** el origen de datos InfluxDB se configura por archivo (`grafana/provisioning/`), sin pasos a mano. No tiene volumen propio porque los tableros también son archivos (A10, paso 3; `grafana/README.md`). El envío de estadísticas de uso está apagado.

**Mosquitto:** un listener MQTT con acceso anónimo. Sin un listener declarado, Mosquitto solo acepta conexiones de la propia máquina, y con un listener declarado el acceso anónimo viene apagado, así que hay que habilitarlo. La autenticación robusta queda excluida por la Sección VIII.B.

**Red y volúmenes:** hay una sola red para todos los contenedores (A6, 6.6) y dos volúmenes, uno para los datos de NATS y otro para los de InfluxDB. Hacia la estación se publican Grafana (3000), el monitoreo de NATS (8222) e InfluxDB (8086), para poder verificar desde la misma máquina. Los tres puertos se publican solo en 127.0.0.1. Los contenedores conservan salida externa, aunque el prototipo no la necesita.

**Salud:** cada servicio tiene una comprobación de salud, que usan la verificación de abajo y, desde A8, el orden de arranque de los componentes propios.

#### Archivos

| Archivo | Contenido |
|---|---|
| `../docker-compose.yml` | Servicios, imágenes, límites, red y volúmenes |
| `nats/nats.conf` | JetStream en disco, topes de almacenamiento, monitoreo HTTP |
| `mosquitto/mosquitto.conf` | Listener MQTT y acceso anónimo |
| `grafana/provisioning/datasources/influxdb.yaml` | Origen de datos InfluxDB, base `middleware` |
| `grafana/provisioning/dashboards/` | Tableros de salud y de telemetría (A10, paso 3) |

La configuración de InfluxDB va como variables de entorno en `docker-compose.yml`, porque son cuatro valores y no hace falta un archivo propio.

#### Cómo se levanta

Con Docker Desktop corriendo, desde la raíz del repositorio:

```bash
docker compose up -d --wait
```

`--wait` vuelve cuando los cuatro servicios pasan su comprobación de salud. Para detener el entorno conservando los datos:

```bash
docker compose down
```

`docker compose down -v` borra también los volúmenes.

#### Cómo se verifica

Los comandos son de Git Bash. En PowerShell, `curl` se escribe `curl.exe`. Entre paréntesis, lo que se obtuvo en la verificación del 17/11/2026.

**1. Los cuatro servicios arrancan sanos.**

```bash
docker compose ps
```

Los cuatro aparecen como `(healthy)`.

**2. Cada contenedor tiene su límite.**

```bash
docker inspect middleware-nats-1 middleware-influxdb-1 middleware-grafana-1 --format '{{.Name}} mem={{.HostConfig.Memory}} swap={{.HostConfig.MemorySwap}} cpu={{.HostConfig.NanoCpus}} {{.Config.Env}}'
```

La memoria y el swap son iguales (201326592, 369098752 y 536870912 bytes, que son 192, 352 y 512 MiB), la CPU aparece en milmillonésimas de núcleo (500000000, 500000000 y 1000000000, que son 0,5, 0,5 y 1 núcleo) y GOMEMLIMIT aparece entre las variables de entorno. El consumo en reposo se ve con:

```bash
docker stats --no-stream
```

(NATS 8 MiB, InfluxDB 41 MiB, Grafana 109 MiB, todos lejos de su límite.)

**3. NATS responde y JetStream está activo.**

```bash
curl -s 127.0.0.1:8222/varz
```

```bash
curl -s 127.0.0.1:8222/jsz
```

En /varz, `"version": "2.12.15"`. En /jsz, `max_memory` 16777216 y `max_storage` 1073741824 (16 MB y 1 GB) y `store_dir` en `/data/jetstream`.

**4. InfluxDB responde y tiene la base.**

```bash
curl -s -i 127.0.0.1:8086/ping
```

```bash
curl -s -G 127.0.0.1:8086/query --data-urlencode "q=SHOW DATABASES"
```

`/ping` devuelve `204 No Content` con `X-Influxdb-Version: 1.13.2`. La lista incluye `middleware`. También aparece `_internal`, la base donde InfluxDB guarda sus propias estadísticas, que viene activa por defecto y también estaba activa en la prueba de A4.

**5. Grafana ve a InfluxDB.**

En el navegador, http://localhost:3000 (usuario y contraseña iniciales `admin`). En Connections, Data sources, InfluxDB, el botón "Save & test" da OK. Por línea de comandos:

```bash
curl -s -u admin:admin 127.0.0.1:3000/api/datasources/uid/influxdb/health
```

(`"status":"OK"`, con 0 mediciones porque la base todavía está vacía.)

**6. Mosquitto entrega un mensaje MQTT 5.0.**

```bash
docker compose exec mosquitto sh -c 'mosquitto_sub -h localhost -V 5 -t prueba/a7 -C 1 -W 5 & sleep 1; mosquitto_pub -h localhost -V 5 -t prueba/a7 -m hola; wait'
```

El suscriptor imprime `hola`.

**7. Los datos sobreviven a un reinicio.** Que la base siga existiendo no alcanza, porque el arranque podría volver a crearla vacía. Se escribe un punto, se baja y se levanta el entorno, y se comprueba que vuelve con el mismo valor y el mismo timestamp:

```bash
curl -s -XPOST "127.0.0.1:8086/write?db=middleware" --data-binary 'prueba_a7,fuente=verificacion valor=42.5 1794830400000000000'
```

```bash
docker compose down && docker compose up -d --wait
```

```bash
curl -s -G 127.0.0.1:8086/query --data-urlencode "db=middleware" --data-urlencode "epoch=ns" --data-urlencode "q=SELECT * FROM prueba_a7"
```

La consulta devuelve `[1794830400000000000,"verificacion",42.5]`, igual que antes del reinicio. Para NATS, en A7 solo se comprueba que el volumen esté montado:

```bash
docker inspect middleware-nats-1 --format '{{range .Mounts}}{{.Type}} {{.Name}} -> {{.Destination}} {{end}}'
```

(`volume middleware_nats-datos -> /data`.) Que JetStream conserve los mensajes se prueba en A10, cuando existan los streams. Al terminar, se borra el punto de prueba:

```bash
curl -s -XPOST 127.0.0.1:8086/query --data-urlencode "db=middleware" --data-urlencode "q=DROP MEASUREMENT prueba_a7"
```
