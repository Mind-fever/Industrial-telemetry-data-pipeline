# A7. Configuración del entorno contenerizado

Esta actividad deja levantados los contenedores de terceros del prototipo: NATS JetStream, InfluxDB y Grafana, que forman parte del middleware o lo acompañan, y Mosquitto, que pertenece al entorno simulado. Los componentes propios (adaptadores, núcleo y persistencia) y los simuladores se suman en A8 a A10. Todo está declarado en `docker-compose.yml`, en la raíz del repositorio. Esta carpeta guarda la configuración de cada servicio.

## Qué se decidió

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

## Archivos

| Archivo | Contenido |
|---|---|
| `../docker-compose.yml` | Servicios, imágenes, límites, red y volúmenes |
| `nats/nats.conf` | JetStream en disco, topes de almacenamiento, monitoreo HTTP |
| `mosquitto/mosquitto.conf` | Listener MQTT y acceso anónimo |
| `grafana/provisioning/datasources/influxdb.yaml` | Origen de datos InfluxDB, base `middleware` |
| `grafana/provisioning/dashboards/` | Tableros de salud y de telemetría (A10, paso 3) |

La configuración de InfluxDB va como variables de entorno en `docker-compose.yml`, porque son cuatro valores y no hace falta un archivo propio.

## Cómo se levanta

Con Docker Desktop corriendo, desde la raíz del repositorio:

```bash
docker compose up -d --wait
```

`--wait` vuelve cuando los cuatro servicios pasan su comprobación de salud. Para detener el entorno conservando los datos:

```bash
docker compose down
```

`docker compose down -v` borra también los volúmenes.

## Cómo se verifica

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
