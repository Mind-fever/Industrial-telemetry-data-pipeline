# Módulo de persistencia y métricas (`cmd/persistencia`)

## Estado actual

**Qué es:** el componente que lleva los eventos de JetStream a InfluxDB. Consume `TELEMETRIA` con el consumidor durable `persistencia`, escribe cada evento en la medición `telemetria` y lo confirma recién después del 204 de InfluxDB. No transforma ni reintenta por su cuenta: ante un fallo común pide la reentrega con 2 s de demora, y un evento que no cumple el MDC recibe Term. Además crea el stream `METRICAS` y su consumidor, escribe las muestras de los cuatro componentes propios con su timestamp, calcula la latencia de ingesta y publica cada 10 s sus contadores, la latencia por fuente y el estado de NATS.

**Archivos:** `main.go`, `lote.go`, `evento.go`, `metricas.go`, `monitoreo.go`, `tomador.go`, `influx.go` y `latencia.go`, con sus pruebas y `testdata/`. La muestra y el publicador están en `internal/metricas/`.

**Cómo se ejecuta:** es el servicio `persistencia` de `docker-compose.yml` (32 MiB sin swap, 0,25 núcleos, sin puerto publicado). Arranca cuando el núcleo está sano y no espera a InfluxDB, porque tiene que seguir corriendo durante un corte de la base. Se levanta con el entorno (`docker compose up -d --build --wait`).

**Cómo se verifica:** la verificación 1 del registro son las pruebas unitarias (`go test ./cmd/persistencia ./internal/metricas`). Las 2 a 9 cubren el ack después del 204, el corte de InfluxDB, el evento escrito y no confirmado, los rechazos y el reinicio de NATS; las 10 a 13, las métricas («Métricas (paso 2)», dentro de «Cómo se verifica»).

**Límites conocidos:**
- El timeout de escritura no cancela una escritura que InfluxDB ya recibió: ante una superposición, la copia cae sobre el mismo punto.
- Un evento válido que InfluxDB rechaza siempre queda pendiente hasta que se corrija la causa y ocupa uno de los 500 lugares sin confirmar.
- Una reentrega puede aportar dos observaciones de latencia, y los percentiles de ventanas distintas no se combinan.
- El fallo común y el 400 genérico durante el aislamiento se comprueban solo con pruebas unitarias.

## Registro de verificación

Lo que sigue es el registro de la construcción y las verificaciones de la persistencia, con las fechas y los resultados de cada corrida.

### A10. Módulo de persistencia y métricas

La persistencia pide eventos al stream `TELEMETRIA`, los escribe en InfluxDB como puntos de la medición `telemetria` y confirma cada evento recién después de que InfluxDB respondió 204 (A4, 4.6; A5, 5.5; A6, 6.4). No transforma, no cambia el timestamp y no reintenta por su cuenta: la que vuelve a entregar es JetStream. Desde el paso 2 consume además el stream `METRICAS`, donde los cuatro componentes propios publican sus contadores cada 10 s, y escribe cada muestra con su propio timestamp (A4, 4.8; A6, 6.5). Las primeras secciones son las del paso 1; las métricas están en "Métricas (paso 2)".

#### Qué se decidió

**Consumidor:** pull y durable (`persistencia`), con ack explícito, espera de confirmación de 30 s, entregas sin límite y como máximo 500 eventos entregados sin confirmar. La persistencia solo crea su consumidor: el stream es del núcleo (A9) y nunca se reconfigura desde acá. Si el stream todavía no existe, espera.

**Lotes:** pide hasta 500 eventos y espera como máximo 100 ms. Con la carga nominal escribe lo que llegó en ese tiempo. Cuando hay atraso, escribe lotes llenos, para no hacer una petición HTTP por evento. El ack sigue siendo uno por evento.

**Escritura:** un POST a `/write` de InfluxDB con el formato de escritura de InfluxDB 1.x (line protocol), con la biblioteca estándar de Go. El timeout es de 10 s, menor que los 30 s de la espera de confirmación. Es una medida práctica, no una garantía: el timeout no cancela una escritura que InfluxDB ya recibió. Si dos escrituras del mismo evento se superponen, terminan en el mismo punto (A4, 4.6). Las redirecciones no se siguen: una redirección es un fallo común, porque si se siguiera hacia algo que responde 204 se confirmarían puntos que `/write` nunca escribió.

**Qué se hace con cada evento:**

| Situación | Decisión | Contador |
|---|---|---|
| InfluxDB respondió 204 | `Ack()` de cada evento del lote, después del 204 | `escrituras_204`, `escritos` |
| El evento no cumple el MDC (JSON ilegible, campo ausente o desconocido, nombre o unidad inválidos, timestamp fuera del rango de InfluxDB) | Term con el motivo, antes de llamar a InfluxDB. Un campo ausente no es un cero: `valor` 0 y `timestamp` 0 se escriben | `terminados`, cuando el Term se envió sin error |
| Fallo común: error de red, timeout, redirección o 5xx | Nak con demora de 2 s para todo el lote | `escrituras_fallidas` |
| InfluxDB respondió 400 de escritura parcial a un lote | Ningún ack. Se escribe evento por evento: se confirman los que reciben 204 y los que siguen rechazados quedan para reentrega, con la causa en el log. Ninguno recibe Term | `rechazos_influx` |
| InfluxDB respondió otro 400 (genérico) a un lote | Ningún ack. Todo el lote queda para reentrega, con una sola petición | `rechazos_genericos` |
| Fallo común o 400 genérico mientras se aísla un lote | Se corta el aislamiento y se conservan ese evento y todos los que faltan | `escrituras_fallidas` o `rechazos_genericos` |

Un 400 de InfluxDB 1.13.2 puede ser una escritura parcial: algunos puntos entraron y otros no, y la respuesta no dice cuáles. Se reconoce por su texto, que empieza con "partial write:" (`tsdb.PartialWriteError`), y solo en ese caso se aísla. Cualquier otro 400 tiene una causa desconocida o común a la petición, y aislar repetiría la falla una vez por evento. Ningún 400 habilita un ack. El aislamiento se corta si no alcanza el tiempo para otra escritura antes de que venza la espera de confirmación. Eso hace menos probable escribir en paralelo con una reentrega, pero no lo impide: la garantía ante una superposición es la idempotencia del punto, porque la copia cae sobre el mismo punto (A4, 4.6).

**Un evento válido que InfluxDB rechaza siempre queda pendiente** hasta que se corrija la causa, con una línea en el log en cada reentrega. El sistema prioriza conservar el dato y deja el problema a la vista, en lugar de descartarlo. Tiene un costo: mientras está pendiente ocupa uno de los 500 lugares de eventos sin confirmar, y cuando comparte lote con otros puede demorar su confirmación. Si un lote de 500 recibe un 400 de escritura parcial y hay tiempo para aislar, puede costar hasta 501 peticiones (el lote y una por evento); un 400 genérico cuesta una sola. Con 500 eventos así, el consumidor llega a su máximo de eventos sin confirmar y deja de recibir eventos nuevos.

**Sin reintentos propios:** la demora de 2 s es la que se le pide a JetStream antes de reentregar. No es una promesa de tiempo de recuperación, que mide A12. Con la base detenida, cada intento puede tardar hasta el timeout de escritura.

**Registro:** cada 204 suma en `escrituras_204`. En el log quedan el primer 204 desde el arranque o desde el último fallo, el primer fallo común desde el arranque o desde el último 204 (también si InfluxDB ya estaba caída al arrancar), cada "Term enviado" con su secuencia y motivo, cada rechazo de InfluxDB (identidad o tamaño del lote, y causa) y todo error al enviar un Ack, un Nak o un Term (`errores_confirmacion`). Un Ack o un Term sin error acredita que se envió; el retiro del mensaje se observa en el estado de JetStream.

**Latencia de ingesta:** para cada evento confirmado, el instante en que se observó el 204 menos el timestamp del evento (A4, 4.8; A6, 6.5). Incluye la espera del lote, la escritura y, durante un corte, el tiempo en la cola. Si un evento se reentrega después de haberse escrito, aporta dos observaciones. Cada 10 s se resume por fuente: cantidad, media, p50, p95 y máximo. Los percentiles son del período, y los de períodos distintos no se combinan exactamente. El MDC admite timestamps desde 1677, y para uno de más de unos 292 años de antigüedad la distancia hasta hoy no entra en un `time.Duration`: esa observación se cuenta como excluida y no entra en el resumen, aunque el evento se escribe igual. La media se calcula con enteros de precisión arbitraria, porque pasar por float64 redondea las duraciones muy grandes.

**Recursos:** 32 MiB de memoria sin swap, 0,25 núcleos y `GOMEMLIMIT` de 28 MiB (A4, 4.7). Sin puerto publicado: `/salud` responde dentro de la red, y una InfluxDB caída no lo marca como enfermo, porque la persistencia tiene que seguir corriendo durante un corte.

#### Métricas (paso 2)

**Muestra (`internal/metricas`):** un JSON con medición, etiquetas, campos enteros, campos reales y su propio timestamp, fijado al tomarla. Los campos van separados por tipo y cada productor los arma con tipos fijos, así un campo es siempre entero (`123i` en el formato de escritura) o siempre real, aunque valga 3 (la CPU de `/varz` llega sin decimales). Los enteros se decodifican directo a `int64` y nunca pasan por float64, que no representa exacto un entero mayor que 2^53. Una muestra con la misma clave como entero y como real, sin campos, con nombres fuera del alfabeto de A5, 5.3 o con el timestamp fuera de rango recibe Term. Si una muestra se reentrega, cae sobre el mismo punto.

**Publicación:** cada componente toma una muestra al arrancar, después una cada 10 s y una última en un cierre ordenado. La muestra de apagado solo existe en un cierre ordenado: el reinicio se reconoce por el cambio del campo `arranque` (el instante de arranque del proceso), aunque se pierda la última muestra del proceso anterior. La toma y la publicación corren en rutinas propias, separadas de la adquisición y del consumo. Entre las dos hay una cola de un lugar: como máximo hay una toma publicándose y otra esperando. Si llega una toma nueva con la cola ocupada (una publicación quedó esperando su PubAck, como el caso de A9 con NATS cayéndose), esa toma se omite. Cada publicación espera el PubAck hasta 1 s y no se reintenta. El cierre lo controla un único flujo: se detiene la toma periódica, se espera a que termine la publicación en curso (con su resultado contado), la toma que haya quedado en la cola se descarta y se cuenta, y recién entonces se toma la final, una sola vez. En la persistencia, la final se toma después de que terminan los lotes en curso de los dos consumidores, así incluye su último incremento y la última ventana de latencia.

**`metricas_no_publicadas`:** cuenta las muestras sin publicación confirmada: las omitidas porque la cola estaba ocupada, las no intentadas porque la conexión figuraba caída y las que fallaron o no recibieron su PubAck a tiempo. Estas últimas tienen resultado incierto: JetStream pudo haberlas guardado. No hay buffer: los contadores son acumulativos y la muestra siguiente trae los totales.

**Estado de la conexión:** cada componente publica solo si su estado propio dice conectado. En los adaptadores lo llevan los avisos de nats.go: la primera conexión exitosa (ConnectHandler), la desconexión y la reconexión. No se marca como conectado al volver de Connect, porque con `RetryOnFailedConnect` Connect vuelve aunque el servidor esté caído. Si el estado es desconectado, la muestra se cuenta sin intentar publicarla: en A9, con NATS caído, una publicación quedó 8 s bloqueada sin respetar el contexto. El núcleo y la persistencia usan el estado que ya tenían, porque se conectan sin `RetryOnFailedConnect` y no arrancan sin NATS.

**Adaptadores sin NATS:** abren la conexión en otra rutina. Aun con `RetryOnFailedConnect`, el primer intento de `nats.Connect` es sincrónico, y con NATS detenido tardó unos 10 s en la verificación: en ese tiempo el adaptador no adquiría. Con la conexión en segundo plano, el adaptador adquiere desde que arranca y publica directo a NATS, sin pasar por el núcleo (A4, 4.8), en cuanto la conexión existe.

**Stream `METRICAS`:** lo crea o lo actualiza la persistencia al arrancar, porque es su consumidora; los demás solo publican en `metricas.<componente>`. Cola de trabajo en disco, que rechaza lo nuevo al llenarse, con 16 MiB (`METRICAS_MAX_BYTES`), una capacidad inicial que se verifica en el paso 4. Si un componente publica antes de que el stream exista, esa muestra se cuenta como no publicada. Su consumidor, `persistencia-metricas`, tiene la misma mecánica que el de telemetría: el mismo procesador, con otra conversión y sin latencia.

**Rutinas de la persistencia:** consumo de telemetría, consumo de métricas, toma de muestras y publicación. Si la escritura de telemetría queda bloqueada, las muestras se siguen tomando y publicando.

**Latencia y log:** un único resumen por período alimenta el log y la muestra, con el mismo timestamp, porque tomar el resumen vacía la ventana. Se publica solo para las fuentes con observaciones en el período.

**Mediciones:**

| Medición | Etiquetas | Campos |
|---|---|---|
| `contadores` | `componente` (`adaptador-modbus-01`, `adaptador-mqtt-01`, `nucleo`, `persistencia`); en la persistencia, también `stream` (`telemetria` o `metricas`) | Los contadores acumulativos de cada componente, `metricas_no_publicadas` y `arranque`, todos enteros. En los adaptadores, `pendientes` es un valor instantáneo (lecturas en el buffer), no un contador acumulativo, aunque viaje en esta medición: el tablero no le calcula tasa. En la persistencia, `metricas_no_publicadas` y `monitoreo_fallido` van solo en la muestra de `stream=telemetria`, para no contarlos dos veces |
| `latencia` | `fuente` | `eventos`, `excluidas`, `media_ns`, `p50_ns`, `p95_ns`, `max_ns` (enteros) |
| `nats` | ninguna | De `/varz`: `memoria_bytes`, `conexiones`, `mensajes_entrada`, `mensajes_salida`, `consumidores_lentos` (enteros) y `cpu` (real, en %) |
| `jetstream_stream` | `stream` | De `/jsz` con `config=true`: `mensajes`, `bytes`, `max_bytes`, `consumidores` |
| `jetstream_consumidor` | `stream`, `consumidor` | `pendientes`, `sin_confirmar`, `reentregados` |

Las muestras de una toma comparten su timestamp, también las de NATS (la consulta a `/varz` y `/jsz` termina hasta 2 s después), y el log de la toma lo escribe como `ts`. Si el monitoreo de NATS no responde, no hay muestra de NATS y suma `monitoreo_fallido`. Si en una ventana todas las observaciones de latencia de una fuente quedaron excluidas, la muestra lleva solo `eventos` (0) y `excluidas`, sin media ni percentiles. Una muestra sin timestamp o con `null` recibe Term (un 0 explícito es válido), y ninguna puede escribir en la medición `telemetria`.

#### Archivos

| Archivo | Contenido |
|---|---|
| `main.go` | Arranque, stream de métricas, consumidores, rutinas |
| `lote.go` | Qué se hace con cada mensaje: ack, Term, Nak, aislamiento |
| `evento.go` | Lectura del evento y comprobación del MDC |
| `metricas.go` | Stream `METRICAS`, lectura de muestras y su punto, latencia como muestra |
| `monitoreo.go` | `/varz` y `/jsz` como muestras |
| `tomador.go` | La toma de cada período: contadores, latencia y NATS, al log y a las muestras |
| `influx.go` | Punto en line protocol y escritura por HTTP |
| `latencia.go` | Resumen de latencia por fuente |
| `testdata/` | Respuestas reales de `/varz` y `/jsz` (18/11/2026) para las pruebas |
| `../../internal/metricas/` | La muestra, el estado de conexión y el publicador |

#### Cómo se verifica

Los comandos son de PowerShell y se corren desde la raíz del repositorio, con Docker Desktop abierto. Entre paréntesis, lo que se obtuvo el 18/11/2026.

**1. Pruebas unitarias.**

```powershell
go test ./cmd/persistencia ./internal/metricas
```

Prueban el punto de los dos ejemplos de A5 (el timestamp `1794830400250000000` exacto y °C sin cambios), cada evento que no cumple el MDC, el ack recién después del 204 (InfluxDB falso que comprueba que no hay acks mientras escribe), las tres filas de rechazos de la tabla, el 400 genérico, una redirección hacia un 204 (cero acks), el lote de un evento rechazado, el corte del aislamiento por tiempo, los errores de Ack y de Term, el timestamp mínimo (ack después del 204 y latencia excluida), la media de una duración de `math.MaxInt64 - 1` ns y los percentiles. Desde el paso 2 prueban también un entero mayor que 2^53 de punta a punta, el tipo fijo de cada campo (`conexiones=3i,cpu=3`), cada muestra inválida, el procesador de métricas, `/varz` y `/jsz` reales a muestras, la toma sin monitoreo, que una sola toma alimenta el log y la muestra de latencia (misma cantidad y mismo p95), que con la conexión caída no se intenta publicar, que una publicación trabada no frena las tomas y deja como máximo una en curso, y que la conexión en segundo plano vuelve enseguida sin servidor. (Todas pasan.)

**2. Entorno de ensayo.** Las verificaciones corren en un proyecto aparte (`-p ensayo-a10`), con volúmenes propios para NATS e InfluxDB, para no tocar el stream ni la base del entorno principal. Usa los mismos puertos, así que el entorno principal se detiene antes:

```powershell
docker compose stop
docker compose -p ensayo-a10 up -d --build --wait nats influxdb nucleo persistencia
```

Las funciones auxiliares se pegan una vez en la sesión. Cada prueba usa un activo propio y timestamps conocidos, para comparar las lecturas enviadas con los puntos persistidos:

```powershell
function Enviar($cuerpo) { try { (Invoke-WebRequest -UseBasicParsing -Method Post -Uri http://127.0.0.1:8090/lecturas -Body $cuerpo -ContentType 'application/json').StatusCode } catch { [int]$_.Exception.Response.StatusCode } }
function Lectura($activo, $bar, $ts) { '{"fuente":"mqtt-01","origen":"planta/linea1/' + $activo + ':presion_bar","valor":' + $bar + ',"timestamp":' + $ts + '}' }
function Consulta($q) { (Invoke-RestMethod ("http://127.0.0.1:8086/query?db=middleware&epoch=ns&q=" + [uri]::EscapeDataString($q))).results[0].series | ForEach-Object { $_.values | ForEach-Object { $_ -join ' ' } } }
function Estado { $s = (Invoke-RestMethod "http://127.0.0.1:8222/jsz?streams=true&consumers=true").account_details.stream_detail | Where-Object name -eq TELEMETRIA; $c = $s.consumer_detail | Where-Object name -eq persistencia; "ultima_secuencia=$($s.state.last_seq) mensajes=$($s.state.messages) pendientes=$($c.num_pending) sin_confirmar=$($c.num_ack_pending) reentregados=$($c.num_redelivered)" }
function Ahora { [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() * 1000000 }
```

Los valores con decimales se arman con `[string]`, que usa el punto decimal: con `-f` y la configuración regional en español saldría una coma, y el núcleo respondería 422.

**3. Un 204 con ack.**

```powershell
$ts = Ahora
Enviar (Lectura 'compresor-1' 1.25 $ts); Start-Sleep 1; Estado
Consulta "SELECT valor, unidad FROM telemetria WHERE activo='compresor-1' AND time = $ts"
docker compose -p ensayo-a10 logs persistencia --tail 1
```

(204. El stream avanzó una secuencia y quedó con 0 mensajes y 0 sin confirmar: el ack lo retiró. El punto tiene el mismo timestamp, 125 kPa. El log dice "InfluxDB respondió 204 ... se confirman 1 eventos". Repetida el mismo día después de la revisión externa, con el cliente que no sigue redirecciones: 204, la última secuencia pasó de 5612 a 5613 con 0 mensajes y 0 sin confirmar, el punto `1795054190218000000 125 kPa` y, a los 10 s, `recibidos=1 escritos=1 escrituras_204=1` y el resto de los contadores en 0.)

**4. Ejemplo de A5 y dos mediciones separadas por 1 ns.**

```powershell
Enviar (Lectura 'compresor-2' 1.25 1794830400250000000); Enviar (Lectura 'compresor-2' 1.26 1794830400250000001)
Consulta "SELECT valor, unidad FROM telemetria WHERE activo='compresor-2'"
```

(Dos puntos: `1794830400250000000 125 kPa` y `1794830400250000001 126 kPa`.)

**5. Corte de InfluxDB y recuperación.** Se detiene la base y se envían 20 lecturas identificadas (activo `compresor-3`, timestamps separados por 1 ms, 1,00 a 1,19 bar):

```powershell
docker compose -p ensayo-a10 stop influxdb
$base = Ahora
0..19 | ForEach-Object { Enviar (Lectura 'compresor-3' ([string](1 + $_ / 100)) ($base + $_ * 1000000)) } | Group-Object
Start-Sleep 20; Estado
docker compose -p ensayo-a10 start influxdb
Start-Sleep 20; Estado
$serie = (Invoke-RestMethod ("http://127.0.0.1:8086/query?db=middleware&epoch=ns&q=" + [uri]::EscapeDataString("SELECT valor, unidad FROM telemetria WHERE activo='compresor-3' AND time >= $base AND time < $($base + 20000000)"))).results[0].series[0].values
(0..19 | Where-Object { $i = $_; $p = $serie | Where-Object { [int64]$_[0] -eq $base + $i * 1000000 }; $p -and [math]::Abs($p[1] - (100 + $i)) -lt 1e-9 -and $p[2] -eq 'kPa' }).Count
```

(Durante el corte, 20 mensajes y 20 sin confirmar, con reentregas; en el log, un solo "escritura fallida ... no such host". Después: 0 mensajes, "InfluxDB respondió 204" y 20 de 20 identidades con valor, unidad y timestamp. La comparación usa una tolerancia porque el núcleo escala en float64: 1,09 × 100 da 109.00000000000001, y eso es lo que se publica y se escribe.)

**6. Evento escrito y no confirmado.** Un consumidor de prueba toma el evento del mismo durable sin ack (nats-box), el punto se escribe a mano como lo haría la persistencia, y después se reanuda la persistencia:

```powershell
docker compose -p ensayo-a10 stop persistencia
$ts = Ahora
Enviar (Lectura 'compresor-4' 1.5 $ts)
docker compose -p ensayo-a10 run --rm nats-box nats consumer next TELEMETRIA persistencia --no-ack
Invoke-RestMethod -Method Post -Uri "http://127.0.0.1:8086/write?db=middleware&precision=ns" -ContentType 'text/plain; charset=utf-8' -Body "telemetria,activo=compresor-4,fuente=mqtt-01,unidad=kPa,variable=presion valor=150 $ts"
Estado
docker compose -p ensayo-a10 start persistencia
Start-Sleep 40; Estado
Consulta "SELECT valor, unidad FROM telemetria WHERE activo='compresor-4' AND time = $ts"
docker compose -p ensayo-a10 logs persistencia --tail 3
```

(Antes de reanudar: 1 mensaje, 1 sin confirmar y el punto ya escrito. Unos 30 s después de la entrega de prueba, JetStream lo reentregó: `reentregas=1`, `escritos=1`, 0 mensajes y un único punto, `150 kPa` con el mismo timestamp.)

**7. Rechazos.** Los eventos que no cumplen el MDC no los puede producir el núcleo, así que se publican directo en el stream con nats-box. La persistencia se detiene antes, para que los cuatro lleguen en el mismo lote:

```powershell
docker compose -p ensayo-a10 stop persistencia
function Publicar($json) { docker compose -p ensayo-a10 run --rm nats-box nats pub telemetria.ensayo --no-templates $json.Replace('"', '\"') }
$ts = Ahora
Publicar ('{"fuente":"ensayo","activo":"sin-valor","variable":"presion","unidad":"kPa","timestamp":' + $ts + '}')
Publicar ('{"fuente":"ensayo","activo":"valor-cero","variable":"presion","unidad":"kPa","valor":0,"timestamp":' + $ts + '}')
Publicar '{"fuente":"ensayo","activo":"sin-timestamp","variable":"presion","unidad":"kPa","valor":1}'
Publicar '{"fuente":"ensayo","activo":"timestamp-cero","variable":"presion","unidad":"kPa","valor":1,"timestamp":0}'
docker compose -p ensayo-a10 start persistencia
Start-Sleep 12; Estado
Consulta "SELECT valor, activo FROM telemetria WHERE fuente='ensayo'"
docker compose -p ensayo-a10 logs persistencia --tail 4
```

(Term para las secuencias 33 y 35, con "faltan campos del MDC: [valor]" y "[timestamp]"; el log de ese día decía "evento descartado", y desde la revisión externa dice "Term enviado". Un 204 con 2 eventos: los puntos `valor-cero` con valor 0 y `timestamp-cero` en el instante 0. `terminados=2`, `escritos=2`. Pasar el JSON por la entrada estándar de PowerShell 5.1 le agrega una marca de orden de bytes: esos cuatro eventos, de un intento anterior, recibieron Term por ilegibles, que también es el comportamiento esperado.)

Escritura parcial con eventos válidos. Una política de retención de 1 h como predeterminada hace que InfluxDB rechace un punto del 16/11 y acepte los actuales:

```powershell
docker compose -p ensayo-a10 exec influxdb influx -database middleware -execute "CREATE RETENTION POLICY corta ON middleware DURATION 1h REPLICATION 1 DEFAULT"
docker compose -p ensayo-a10 stop persistencia
$ts = Ahora; $viejo = 1794830400250000007
Enviar (Lectura 'compresor-7' 1 $ts); Enviar (Lectura 'compresor-7' 2 $viejo); Enviar (Lectura 'compresor-8' 3 $ts)
docker compose -p ensayo-a10 start persistencia
Start-Sleep 7; Estado
docker compose -p ensayo-a10 exec influxdb influx -database middleware -execute "ALTER RETENTION POLICY autogen ON middleware DEFAULT"
Start-Sleep 5; Estado
Consulta "SELECT valor, activo FROM corta.telemetria WHERE activo='compresor-7' OR activo='compresor-8'"
Consulta "SELECT valor, activo FROM autogen.telemetria WHERE activo='compresor-7'"
```

(El lote de 3 recibió 400, "partial write: dropped 1 points outside retention policy". Los dos actuales se confirmaron, cada uno con su 204. El viejo quedó 1 sin confirmar, con una línea "rechazado por InfluxDB, queda para reentrega" cada 2 s y `terminados=0`. Al corregir la política se escribió y se confirmó: 0 mensajes y el punto `1794830400250000007 200`.)

El fallo común y el 400 genérico durante el aislamiento se comprueban con la prueba unitaria `TestFalloComunCortaElAislamiento`, y el 400 genérico de un lote, con `TestRechazoGenericoDevuelveElLote`. En el ensayo no se puede provocar en el momento justo sin agregar un modo de falla al programa.

**8. Reinicio de NATS con telemetría pendiente.** Con la persistencia detenida, se aceptan 20 lecturas con timestamps separados por 1 ns, se reinicia NATS conservando su volumen y, cuando NATS está sano, se reanuda la persistencia (si la conexión inicial falla, la persistencia termina):

```powershell
docker compose -p ensayo-a10 stop persistencia
$base = Ahora
0..19 | ForEach-Object { Enviar (Lectura 'compresor-9' ([string](2 + $_ / 8)) ($base + $_)) } | Group-Object
docker compose -p ensayo-a10 restart nats
docker compose -p ensayo-a10 up -d --wait nats
docker compose -p ensayo-a10 start persistencia
Start-Sleep 15; Estado
$serie = (Invoke-RestMethod ("http://127.0.0.1:8086/query?db=middleware&epoch=ns&q=" + [uri]::EscapeDataString("SELECT valor, unidad FROM telemetria WHERE activo='compresor-9' AND time >= $base AND time < $($base + 20)"))).results[0].series[0].values
(0..19 | Where-Object { $i = $_; $p = $serie | Where-Object { [int64]$_[0] -eq $base + $i }; $p -and [math]::Abs($p[1] - (200 + 12.5 * $i)) -lt 1e-9 -and $p[2] -eq 'kPa' }).Count
```

(Veinte 204 y 20 de 20 identidades con valor, unidad y timestamp. Esta corrida tenía las dos fuentes simuladas activas, así que el stream también acumuló sus eventos y quedó en 0 al final.)

**9. Pipeline completo.**

```powershell
docker compose -p ensayo-a10 up -d --build --wait
Start-Sleep 25; Estado
docker compose -p ensayo-a10 logs persistencia --tail 3
```

(0 mensajes en el stream, `escritos` igual a `recibidos` y unos 300 eventos por fuente en 10 s. La latencia mediana de punta a punta observada fue de 78 ms (Modbus) y 91 ms (MQTT). La persistencia usaba unos 10 MiB. Es una comprobación funcional, no una medición, que es de la Fase IV.)

Al terminar, `docker compose -p ensayo-a10 down` detiene el ensayo y conserva sus volúmenes. `docker compose -p ensayo-a10 down -v` los borra.

##### Métricas (paso 2)

Se corren en otro proyecto de ensayo, `ensayo-a10-p2`, con volúmenes propios y el pipeline completo. Se baja antes el entorno principal (`docker compose stop`).

```powershell
docker compose -p ensayo-a10-p2 up -d --build --wait
```

```powershell
function Q($q) { (Invoke-RestMethod ("http://127.0.0.1:8086/query?db=middleware&epoch=ns&q=" + [uri]::EscapeDataString($q))).results[0].series }
function J { $j = (Invoke-RestMethod "http://127.0.0.1:8222/jsz?streams=true").account_details.stream_detail; $t = $j | Where-Object name -eq TELEMETRIA; $m = $j | Where-Object name -eq METRICAS; "$(Get-Date -Format o),$($t.state.messages),$($t.state.bytes),$($m.state.messages),$($m.state.bytes),$($m.state.last_seq)" }
```

**10. Muestras en InfluxDB.**

```powershell
Start-Sleep 25
Q "SELECT COUNT(arranque) FROM contadores GROUP BY componente, stream" | ForEach-Object { "$($_.tags.componente) $($_.tags.stream): $($_.values[0][1])" }
Q "SELECT * FROM latencia GROUP BY fuente ORDER BY time DESC LIMIT 1" | ForEach-Object { "$($_.tags.fuente): $($_.columns -join ',') = $($_.values[0] -join ',')" }
Q "SELECT * FROM jetstream_stream GROUP BY stream ORDER BY time DESC LIMIT 1" | ForEach-Object { "$($_.tags.stream): $($_.columns -join ',') = $($_.values[0] -join ',')" }
```

(Las cinco series de `contadores` con 3 o 4 muestras a los 25 s, la latencia de las dos fuentes, `nats`, los dos streams con su `max_bytes` (268435456 y 16777216) y los dos consumidores. Los adaptadores arrancaron antes de que la persistencia creara `METRICAS`, así que su primera muestra se contó como no publicada.)

**11. Adaptador sin NATS.** Con NATS detenido, se reinicia el adaptador Modbus. Se anota el `arranque` de su log y, al volver NATS, se busca su primera muestra recibida:

```powershell
docker compose -p ensayo-a10-p2 stop nats
docker compose -p ensayo-a10-p2 restart adaptador-modbus
Start-Sleep 35
docker compose -p ensayo-a10-p2 logs adaptador-modbus --since 38s
docker compose -p ensayo-a10-p2 start nats
Start-Sleep 25
$desde = [DateTimeOffset]::UtcNow.AddSeconds(-70).ToString("yyyy-MM-ddTHH:mm:ssZ")
Q "SELECT arranque, leidas, metricas_no_publicadas FROM contadores WHERE componente='adaptador-modbus-01' AND time > '$desde' ORDER BY time ASC" | ForEach-Object { $_.values | ForEach-Object { $_ -join ',' } }
```

(El adaptador registró `arranque=1795056556645464843` a las 23:49:16, en el mismo segundo del reinicio, y siguió adquiriendo con NATS caído: `leidas` 270, 570 y 870 a las 23:49:26, :36 y :46, con `pendientes` igual a `leidas` porque el núcleo respondía 503, y `metricas_no_publicadas` 1, 2 y 3. NATS volvió a las 23:49:53, el núcleo aceptó lo retenido y el adaptador registró "NATS conectado" a las 23:49:56. La primera muestra recibida de ese proceso, la de las 23:50:06, trae el mismo `arranque` (`1795056556645464843`), con `leidas=1470` y `metricas_no_publicadas=5`. La primera corrida de esta verificación mostró que `nats.Connect` tardaba unos 10 s con NATS detenido y el adaptador no adquiría mientras tanto: de ahí la conexión en segundo plano.)

**12. Escritura de telemetría bloqueada.** Con InfluxDB pausada, cada escritura espera el timeout de 10 s:

```powershell
J
docker compose -p ensayo-a10-p2 pause influxdb
foreach ($i in 1..4) { Start-Sleep 10; J }
docker compose -p ensayo-a10-p2 unpause influxdb
```

(En 40 s de pausa, `METRICAS` avanzó de la secuencia 260 a la 303, unas 10 muestras cada 10 s, y la persistencia escribió su log en cada período: las muestras se siguieron tomando y publicando mientras `escrituras_fallidas` sumaba una por timeout. Al reanudar, los dos streams volvieron a 0.)

**13. Corte de InfluxDB de 90 s con NATS disponible (pedido 4 de Román).** Durante el corte, un bucle guarda cada 5 s el estado de los dos streams desde `/jsz`, con la hora de la estación: es la observación externa a InfluxDB.

```powershell
docker compose -p ensayo-a10-p2 stop influxdb
$inicio = [DateTimeOffset]::UtcNow
$obs = while (([DateTimeOffset]::UtcNow - $inicio).TotalSeconds -lt 90) { Start-Sleep 5; J }
docker compose -p ensayo-a10-p2 start influxdb
$fin = [DateTimeOffset]::UtcNow
Start-Sleep 30
$obs
$ini = $inicio.ToUnixTimeMilliseconds() * 1000000; $hasta = $fin.ToUnixTimeMilliseconds() * 1000000
Q "SELECT COUNT(arranque) FROM contadores WHERE time >= $ini AND time <= $hasta GROUP BY componente, stream" | ForEach-Object { "$($_.tags.componente) $($_.tags.stream): $($_.values[0][1])" }
Q "SELECT mensajes, bytes FROM jetstream_stream WHERE stream='metricas' AND time >= $ini AND time <= $hasta" | ForEach-Object { $_.columns -join ','; $_.values | ForEach-Object { $_ -join ',' } }
```

(Corte de 23:51:43,9 a 23:53:15,0, 91 s: son las horas en que volvieron `docker compose stop` y `docker compose start`, o sea, se detuvo y arrancó el contenedor, no el momento en que InfluxDB volvió a responder, que esta corrida no registró. Durante el corte, `TELEMETRIA` creció 300 eventos cada 5 s, hasta 5460 y 1.408.281 bytes, y `METRICAS` unas 10 muestras cada 10 s, hasta 93 y 28.001 bytes. En InfluxDB quedaron 9 muestras por serie con timestamp dentro del corte, una cada 10 s, en su instante original y no en el de la recuperación. Los timestamps, consultados el 19/11/2026 en los volúmenes conservados del ensayo:)

| Serie | Timestamps dentro del corte (hora de la estación) |
|---|---|
| `contadores`, `adaptador-modbus-01` | 23:51:46,6; 23:51:56,6; 23:52:06,6; 23:52:16,6; 23:52:26,6; 23:52:36,6; 23:52:46,6; 23:52:56,6; 23:53:06,6 |
| `contadores`, `adaptador-mqtt-01` | 23:51:53,8; 23:52:03,8; 23:52:13,8; 23:52:23,8; 23:52:33,8; 23:52:43,8; 23:52:53,8; 23:53:03,8; 23:53:13,8 |
| `contadores`, `nucleo` | 23:51:48,7; 23:51:58,7; 23:52:08,7; 23:52:18,7; 23:52:28,7; 23:52:38,7; 23:52:48,7; 23:52:58,7; 23:53:08,7 |
| `contadores`, `persistencia` (los dos `stream`) | 23:51:49,5; 23:51:59,5; 23:52:09,5; 23:52:19,5; 23:52:29,5; 23:52:39,5; 23:52:49,5; 23:52:59,5; 23:53:09,5 |
| `nats` (consultada por separado) | Los mismos nueve instantes que la persistencia, que es la que la toma |

(Los valores coinciden con la observación externa de `/jsz`:)

| Instante | Muestra en InfluxDB (`jetstream_stream`) | Observación externa más cercana |
|---|---|---|
| 23:51:49,46 | `metricas`: 3 mensajes, 977 bytes | 23:51:48,93: 3 mensajes, 977 bytes |
| 23:52:29,46 | `metricas`: 45 mensajes, 13.547 bytes | 23:52:29,07: 45 mensajes, 13.547 bytes |
| 23:53:09,46 | `metricas`: 85 mensajes, 25.633 bytes | 23:53:09,19: 85 mensajes, 25.633 bytes |
| 23:52:09,46 | `telemetria`: 1590 mensajes | 23:52:08,99: 1560; 23:52:14,01: 1860 |

(La primera muestra de latencia después del corte, a las 23:53:19,5, tiene 2880 eventos por fuente con mediana de 45 s y máximo de 93 s: incluye el tiempo en la cola. La siguiente, a las 23:53:29, ya mide 0,1 s.)

(Observación adicional del escritor, no resultado del bloque de comandos de arriba: el bucle de observación siguió después del corte. A las 23:53:14,2, /jsz mostraba 5460 mensajes en TELEMETRIA y 93 en METRICAS. A las 23:53:19,5 ya se habían observado escrituras confirmadas tras el corte. A las 23:53:20,0, /jsz mostraba ambos streams en cero. El instante exacto en que InfluxDB volvió a responder no se registró.)

Al terminar, `docker compose -p ensayo-a10-p2 down` detiene el ensayo y conserva sus volúmenes.

Salvo la repetición de la verificación 3, las verificaciones 2 a 9 se corrieron antes de la revisión externa (redirecciones, 400 genérico, Term contado después del envío, latencia con valores extremos y registro del primer fallo al arrancar). Esos cambios están cubiertos por las pruebas unitarias; el comportamiento verificado en el ensayo no cambió. Dos comandos se ajustaron después de la corrida: la consulta de la verificación 6 filtra además por el timestamp de esa corrida, y la verificación 8 espera a que NATS esté sano antes de reanudar la persistencia (en la corrida, la persistencia se reanudó 5 s después del reinicio y conectó).
