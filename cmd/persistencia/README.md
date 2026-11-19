# A10. Módulo de persistencia (paso 1: telemetría)

La persistencia pide eventos al stream `TELEMETRIA`, los escribe en InfluxDB como puntos de la medición `telemetria` y confirma cada evento recién después de que InfluxDB respondió 204 (A4, 4.6; A5, 5.5; A6, 6.4). No transforma, no cambia el timestamp y no reintenta por su cuenta: la que vuelve a entregar es JetStream. Este paso no incluye las métricas, que llegan en el paso 2: hasta entonces, los contadores y la latencia van al log cada 10 s.

## Qué se decidió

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

## Archivos

| Archivo | Contenido |
|---|---|
| `main.go` | Arranque, consumidor, bucle de lotes, contadores y latencia al log |
| `lote.go` | Qué se hace con cada evento: ack, Term, Nak, aislamiento |
| `evento.go` | Lectura del evento y comprobación del MDC |
| `influx.go` | Punto en line protocol y escritura por HTTP |
| `latencia.go` | Resumen de latencia por fuente |

## Cómo se verifica

Los comandos son de PowerShell y se corren desde la raíz del repositorio, con Docker Desktop abierto. Entre paréntesis, lo que se obtuvo el 18/11/2026.

**1. Pruebas unitarias.**

```powershell
go test ./cmd/persistencia
```

Prueban el punto de los dos ejemplos de A5 (el timestamp `1794830400250000000` exacto y °C sin cambios), cada evento que no cumple el MDC, el ack recién después del 204 (InfluxDB falso que comprueba que no hay acks mientras escribe), las tres filas de rechazos de la tabla, el 400 genérico, una redirección hacia un 204 (cero acks), el lote de un evento rechazado, el corte del aislamiento por tiempo, los errores de Ack y de Term, el timestamp mínimo (ack después del 204 y latencia excluida), la media de una duración de `math.MaxInt64 - 1` ns y los percentiles. (Todas pasan.)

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

(204. El stream avanzó una secuencia y quedó con 0 mensajes y 0 sin confirmar: el ack lo retiró. El punto tiene el mismo timestamp, 125 kPa. El log dice "InfluxDB respondió 204 ... se confirman 1 eventos". Repetida el mismo día después de la revisión de Codex, con el cliente que no sigue redirecciones: 204, la última secuencia pasó de 5612 a 5613 con 0 mensajes y 0 sin confirmar, el punto `1795054190218000000 125 kPa` y, a los 10 s, `recibidos=1 escritos=1 escrituras_204=1` y el resto de los contadores en 0.)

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

(Term para las secuencias 33 y 35, con "faltan campos del MDC: [valor]" y "[timestamp]"; el log de ese día decía "evento descartado", y desde la revisión de Codex dice "Term enviado". Un 204 con 2 eventos: los puntos `valor-cero` con valor 0 y `timestamp-cero` en el instante 0. `terminados=2`, `escritos=2`. Pasar el JSON por la entrada estándar de PowerShell 5.1 le agrega una marca de orden de bytes: esos cuatro eventos, de un intento anterior, recibieron Term por ilegibles, que también es el comportamiento esperado.)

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

Salvo la repetición de la verificación 3, las verificaciones 2 a 9 se corrieron antes de la revisión de Codex (redirecciones, 400 genérico, Term contado después del envío, latencia con valores extremos y registro del primer fallo al arrancar). Esos cambios están cubiertos por las pruebas unitarias; el comportamiento verificado en el ensayo no cambió. Dos comandos se ajustaron después de la corrida: la consulta de la verificación 6 filtra además por el timestamp de esa corrida, y la verificación 8 espera a que NATS esté sano antes de reanudar la persistencia (en la corrida, la persistencia se reanudó 5 s después del reinicio y conectó).
