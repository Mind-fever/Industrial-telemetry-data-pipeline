# A10, paso 3. Tableros de Grafana

Dos tableros, cargados desde archivos al arrancar Grafana. El de salud del pipeline muestra lo que pide el Alcance: "la latencia de ingesta, el estado de actividad de los nodos y las tasas de error de procesamiento" (Sección VIII.A; A4, 4.8; A6, 6.5). El de telemetría muestra las variables de proceso normalizadas, con los nombres y las unidades del MDC (A5, 5.5). Grafana lee de InfluxDB y queda fuera del camino del dato (A4, 4.3). Los tableros no agregan métricas: usan solo las que publican los cuatro componentes desde el paso 2 (`cmd/persistencia/README.md`, "Métricas (paso 2)").

## Qué se decidió

**Archivos:** los tableros son `provisioning/dashboards/salud.json` y `telemetria.json`, y no se pueden editar desde la interfaz. Grafana no tiene volumen: cada vez que se recrea el contenedor vuelve a leer los archivos, y el usuario y la contraseña vuelven a ser los iniciales (`admin`). El tablero de salud es la página de inicio. Actualizan cada 10 s, el mismo período en que se publican las métricas.

**Estado de los nodos (A4, 4.8):** tres indicadores que se leen distinto. Los de la fila "Estado ahora" se refieren siempre al presente: sus consultas usan el instante actual de InfluxDB (`now()`) y no el rango elegido, así que valen igual si se abre el tablero sobre un corte de hace una hora. El historial de esa fila ("Escritura por stream") sí sigue el rango elegido.

| Indicador | De dónde sale | Qué dice |
|---|---|---|
| Consulta a InfluxDB | Una consulta mínima (`SHOW DATABASES`) | Si Grafana pudo consultar la base. Si falla, todo el tablero queda sin observación: la base no deja ver nada, y eso no dice que los componentes se detuvieron |
| Escritura de telemetria y Escritura de metricas (último minuto) | Diferencia entre muestras consecutivas de la persistencia dentro del último minuto, un panel por stream (nunca sumados): `escrituras_fallidas` (fallos comunes), `rechazos_influx` (rechazos parciales), `rechazos_genericos` y `escrituras_204` | Fallos observados entre las muestras del último minuto. Se usa el cambio y no el acumulado, que dejaría la base en rojo para siempre después de su primera caída. Un cero en fallos comunes se lee "sin fallos comunes nuevos observados". Con menos de dos muestras en el minuto: "sin dato suficiente". Un fallo y un 204 dentro del mismo minuto no dicen cuál fue primero |
| NATS observado | Hora de la última muestra de `/varz` | Hace cuánto se observó NATS. La muestra la toma la persistencia: si la persistencia no publica, envejece aunque NATS funcione |

Con eso se distinguen tres situaciones: la base no deja observar (triángulos rojos y "sin observación"), la base responde pero faltan avisos (componentes inactivos), y hubo un fallo de escritura y la escritura se reanudó. Esto último se afirma con el historial "Escritura por stream": barras de fallos en unos tramos y, en un tramo posterior, escrituras 204 de `telemetria` que aumentan. Cada evidencia permite afirmar una cosa distinta: una consulta que responde con una muestra reciente dice que se puede observar; un 204 de telemetría que aumenta después del fallo dice que la persistencia volvió a escribir; que se drenó el atraso lo dicen el estado del stream (`/jsz`, mensajes en 0) o las identidades atrasadas encontradas en InfluxDB, no el tablero.

**Qué muestra Grafana 12.1.1 cuando la consulta falla (verificación 18):** cada panel lleva un triángulo rojo en el título, y al pasar el mouse se ve el error (con InfluxDB detenido: `dial tcp: lookup influxdb on 127.0.0.11:53: no such host`). Además, cada panel muestra su texto de "sin valor": "sin observación" en "Consulta a InfluxDB", "sin dato suficiente" en los de escritura, "sin dato" en "NATS observado" y "No data" en tablas y gráficos. Esos textos también aparecen cuando la consulta responde vacía, así que lo que distingue la falla de la base es el triángulo rojo y "sin observación".

**Activo e inactivo:** la tabla "Componentes" lista los componentes vistos en las últimas 24 h, con la hora de su última muestra (contada desde ahora) y el arranque de su proceso. Un componente está activo si mandó al menos una muestra en los últimos 30 s (tres períodos de publicación) e inactivo si no. Las dos consultas usan `now()` de InfluxDB, no el rango del tablero: una trae el inventario de 24 h y la otra cuenta las muestras de cada componente desde `now() - 30s`. Esa cuenta se une con un cero por cada componente del inventario, así nunca vuelve vacía (si nadie publica, por ejemplo con la persistencia detenida, todos quedan en 0, inactivos, en lugar de desaparecer la columna). El estado sale de esa cuenta, que no puede ser negativa. Grafana une las dos tablas por componente. InfluxDB 1.13 conserva solo los campos de la primera subconsulta cuando une varias en `FROM`, por eso las dos subconsultas de la cuenta tienen el mismo campo. Un componente que nunca publicó, o que lleva más de 24 h sin hacerlo, no aparece.

**Franja de actividad:** cuenta las muestras de cada componente en intervalos de 10 s del reloj. Un intervalo vacío (gris) significa "sin muestra en este intervalo", no "inactivo": dos avisos separados por poco más de 10 s pueden dejar un intervalo vacío, y el intervalo en curso puede estar vacío todavía. "Inactivo" queda reservado para una ausencia de más de 30 s, que se ve en "Separación entre muestras" (tiempo entre cada muestra y la anterior, con una línea roja en 30 s) y en la tabla.

**Reinicios:** una anotación marca cada cambio del campo `arranque` de un componente. Aparece en la primera muestra observada del proceso nuevo y dice qué componente fue. Se marca aunque se haya perdido la última muestra del proceso anterior. La serie `stream=metricas` de la persistencia no se mira, para no marcarla dos veces. El tramo de tasa que cruza el cambio va desde la última muestra del proceso anterior hasta la marca, y no se interpreta. Si el contador nuevo es menor que el viejo, la tasa da negativa y `non_negative_derivative` la descarta. Pero si se pierde la muestra de arranque del proceso nuevo (con los contadores en 0), por ejemplo porque NATS no estaba disponible, la primera muestra recibida puede traer un total mayor que el último del proceso anterior, y la tasa de ese tramo sale positiva y falsa. El tablero la conserva y la descripción de cada panel de tasas dice que no se interpreta. Límite: un reinicio justo al comienzo del rango visible no se marca, porque no hay una muestra anterior con qué comparar.

**Tasas:** contadores acumulativos con `non_negative_derivative(campo, 1s)`, por serie, entre muestras consecutivas. Son errores (o eventos) por segundo, no proporciones. Un 422 se cuenta en `rechazadas` del núcleo y en `rechazadas` del adaptador: los paneles no los suman. `pendientes` de los adaptadores es un valor instantáneo y se grafica tal cual.

**Latencia:** cada punto es la mediana, el p95 o el máximo de una ventana de 10 s de la persistencia, sin agregar, porque los percentiles de ventanas distintas no se combinan. Una ventana sin observaciones no trae percentiles, y la serie queda cortada: la línea se corta cuando dos puntos consecutivos están a más de 15 s (la cadencia es de 10 s), así que una sola toma faltante ya se ve como hueco, nunca como cero. Escala logarítmica, porque después de un corte la latencia pasa de décimas de segundo a minutos.

**Telemetría:** las listas de fuente, activo y variable se leen de las etiquetas de InfluxDB, encadenadas (los activos de las fuentes elegidas y las variables de esos activos). Hay un panel por variable, con una serie por fuente y activo y la unidad en la leyenda. Cada punto es el último valor de su intervalo de dibujo, no un promedio, para no inventar valores en estados discretos (`en_marcha` no vale 0,4), y la línea es escalonada: se mantiene hasta el punto siguiente, así `en_marcha` pasa de 0 a 1 sin valores intermedios. El intervalo de dibujo crece con el rango, con 2 s como mínimo porque las fuentes publican una vez por segundo. Un intervalo sin datos queda vacío (`fill(null)`) y corta la línea: un intervalo de dibujo sin muestras se ve como hueco, y una señal continua no aparenta interrupciones. Al ampliar el rango, una ausencia corta puede compartir intervalo con una lectura válida y no verse. Una fuente nueva aparece sin cambiar el archivo (A4, 4.4).

**Presentación:** el color tiene el mismo significado en todo el tablero de salud. Modbus y `adaptador-modbus-01` van en azul, MQTT y `adaptador-mqtt-01` en naranja, el núcleo en violeta y la persistencia en verde azulado. El stream de telemetría va en verde azulado y el de métricas en amarillo. Donde el color identifica la fuente o el stream, lo demás se distingue por el trazo: los percentiles (p50 continuo, p95 con rayas, máximo con puntos), los tipos de error de los adaptadores y el stream en los errores de la persistencia (métricas con rayas). Los tipos de error de un mismo componente tienen colores distintos. Las leyendas usan nombres en castellano, sin nombres de campos. Los paneles de errores arrancan en una escala de 0 a 0,5 por segundo y crecen si hace falta, para que un fallo aislado entre dos muestras (unos 0,1 por segundo) se vea. "Lecturas pendientes" está en lecturas, con escala mínima de 0 a 10, y "Separación entre muestras" llega al menos a 35 s, para que se vea la línea de 30 s. Los colores fijos nombran solo a las dos fuentes y los cuatro componentes actuales: una fuente nueva aparece con un color automático, sin cambiar las consultas. En Grafana, una expresión de renombre o de selección escrita sin barras se compara contra el nombre entero; por eso van entre barras (`/…/`).

**El tablero sirve para ver, no para medir:** las mediciones de la Fase IV salen de consultas propias a InfluxDB. Con el tablero abierto, Grafana consulta InfluxDB cada 10 s, e InfluxDB está dentro del presupuesto del middleware: la medición base de A13 se hace con el tablero cerrado (decisión experimental propia), y cada corrida registra si había un navegador refrescándolo.

## Paneles del tablero de salud

| Fila | Panel | Medición y campos |
|---|---|---|
| Estado ahora | Consulta a InfluxDB, Escritura de telemetria, Escritura de metricas, NATS observado, Componentes, Escritura por stream (historial) | `contadores` (`arranque`, `escrituras_fallidas`, `rechazos_influx`, `rechazos_genericos`, `escrituras_204`), `nats` |
| Actividad | Muestras por intervalo de 10 s, Separación entre muestras, Progreso del dato | `contadores` (`arranque`; `leidas`, `publicadas`, `escritos`) |
| Latencia de ingesta | Latencia por fuente | `latencia` (`p50_ns`, `p95_ns`, `max_ns`) |
| Tasas de error | Núcleo, Adaptadores, Persistencia | `contadores` (los contadores de rechazo, descarte y fallo de cada componente) |
| Buffers y NATS | Pendientes en los adaptadores, Ocupación y mensajes de los streams, Consumidores, NATS | `contadores` (`pendientes`), `jetstream_stream`, `jetstream_consumidor`, `nats` |

Cada panel tiene una descripción (el ícono "i" junto al título) que dice cómo leerlo.

## Archivos

| Archivo | Contenido |
|---|---|
| `provisioning/datasources/influxdb.yaml` | Origen de datos InfluxDB, base `middleware` (A7) |
| `provisioning/dashboards/tableros.yaml` | Carga de los tableros desde esta carpeta, sin edición desde la interfaz |
| `provisioning/dashboards/salud.json` | Tablero de salud del pipeline (`uid` `salud-pipeline`) |
| `provisioning/dashboards/telemetria.json` | Tablero de telemetría (`uid` `telemetria`) |

En `docker-compose.yml`, `GF_DASHBOARDS_DEFAULT_HOME_DASHBOARD_PATH` hace del tablero de salud la página de inicio. Los límites y el puerto no cambian.

## Cómo se ve funcionando

Con el entorno levantado, abrir http://127.0.0.1:3000 (usuario y contraseña `admin`; Grafana pide cambiarla, se puede omitir). La página de inicio es el tablero de salud. El de telemetría está en Dashboards. Durante un corte de InfluxDB, el tablero no muestra datos nuevos: triángulos rojos y "sin observación". Lo que pasa mientras tanto se ve afuera de InfluxDB, en `/jsz` (http://127.0.0.1:8222/jsz?streams=true), con los streams creciendo. Al volver la base, las muestras del corte aparecen en su hora original (pedido 4 de Román).

## Cómo se verifica

Se corren en otro proyecto de ensayo, `ensayo-a10-p3`, con volúmenes propios, bajando antes el entorno principal. Dos corridas el 19/11/2026, horas de la estación (-03:00). La primera (de 01:51 a 02:02) se corrió con equivalentes de `curl` desde Git Bash. La segunda (de 02:35 a 02:44), después de la revisión de Codex, repitió las verificaciones afectadas por los cambios de paneles: los comandos de las verificaciones 14, 18 y 19 y la consulta de escritura de la 15 se corrieron tal como están abajo, en Windows PowerShell 5.1; los demás son la transcripción a PowerShell de lo corrido con `curl`. Lo que se ve en el tablero se comprobó en el navegador.

Windows PowerShell 5.1 muestra `°C` como `Â°C` en las respuestas de InfluxDB: decodifica mal la respuesta, que llega en UTF-8 con `charset=utf-8`. Lo guardado es correcto (con `curl`, los bytes son `C2 B0 43`).

```powershell
docker compose stop
```

```powershell
docker compose -p ensayo-a10-p3 up -d --build --wait
```

```powershell
function Q($q) { (Invoke-RestMethod ("http://127.0.0.1:8086/query?db=middleware&epoch=ns&q=" + [uri]::EscapeDataString($q))).results[0].series }
$G = @{ Authorization = "Basic " + [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes("admin:admin")) }
```

**14. Los tableros cargan.**

```powershell
(Invoke-RestMethod "http://127.0.0.1:3000/api/search?type=dash-db" -Headers $G) | Select-Object uid, title
(Invoke-RestMethod "http://127.0.0.1:3000/api/datasources/uid/influxdb/health" -Headers $G).message
(docker compose -p ensayo-a10-p3 logs grafana | Select-String "provisioning.dashboard" | Select-String "level=error").Count
(Invoke-RestMethod "http://127.0.0.1:3000/api/dashboards/home" -Headers $G).dashboard.title
```

(Los dos tableros, `salud-pipeline` y `telemetria`; el origen de datos responde, "6 measurements found"; 0 errores de carga de tableros en el log; la página de inicio es "Salud del pipeline".)

**15. Los paneles tienen datos.** Las consultas de los paneles, corridas directo contra InfluxDB:

```powershell
Q "SELECT last(arranque) / 1000000 AS arranque FROM contadores WHERE time > now() - 24h AND stream <> 'metricas' GROUP BY componente" | ForEach-Object { "$($_.tags.componente): $($_.values[0] -join ',')" }
Q "SELECT sum(f) AS fallos_comunes, sum(e) AS escrituras_204 FROM (SELECT non_negative_difference(escrituras_fallidas) AS f, non_negative_difference(escrituras_204) AS e FROM contadores WHERE componente = 'persistencia' AND time > now() - 1m GROUP BY stream) GROUP BY stream" | ForEach-Object { "$($_.tags.stream): $($_.values[0][1..2] -join ',')" }
Q "SELECT p50_ns, p95_ns, max_ns FROM latencia WHERE time > now() - 5m GROUP BY fuente" | ForEach-Object { "$($_.tags.fuente): $($_.values[-1] -join ',')" }
Q "SELECT bytes, max_bytes, mensajes FROM jetstream_stream WHERE time > now() - 5m GROUP BY stream" | ForEach-Object { "$($_.tags.stream): $($_.values[-1] -join ',')" }
Q "SHOW TAG VALUES FROM telemetria WITH KEY = variable" | ForEach-Object { $_.values | ForEach-Object { $_[1] } }
```

(Los cuatro componentes con su `arranque`; 0 fallos de escritura en el último minuto (segunda corrida, por stream: `metricas` 0 fallos y 20 escrituras 204, `telemetria` 0 y 166); latencia de las dos fuentes con p50 de 83 a 95 ms; los dos streams vacíos, con `max_bytes` 268435456 y 16777216; cinco variables: `en_marcha`, `energia`, `presion`, `temperatura` y `velocidad`. En el navegador, todos los paneles con datos, y en el de temperatura, las dos fuentes en el mismo panel, con el mismo nombre y la misma unidad.)

**16. Inactivo frente a reinicio.** Se pausa el adaptador MQTT 40 s, se lo reanuda y se reinicia el núcleo:

```powershell
docker compose -p ensayo-a10-p3 pause adaptador-mqtt
Start-Sleep 40
```

(En el tablero: la fila `adaptador-mqtt-01` sigue en la tabla y pasa a inactiva, con "2 minutes ago"; las otras tres siguen activas.)

```powershell
docker compose -p ensayo-a10-p3 unpause adaptador-mqtt
Start-Sleep 25
docker compose -p ensayo-a10-p3 restart nucleo
Start-Sleep 30
Q "SELECT elapsed(arranque, 1ms) FROM contadores WHERE componente='adaptador-mqtt-01' AND time > now() - 3m" | ForEach-Object { $_.values | ForEach-Object { $_ -join ',' } }
Q "SELECT arranque, publicadas FROM contadores WHERE componente='nucleo' AND time > now() - 70s" | ForEach-Object { $_.values | ForEach-Object { $_ -join ',' } }
```

(Primera corrida. Pausa de 01:51:55 a 01:53:39. La primera muestra después de la pausa, a las 01:53:39,26, está a 106,3 s de la anterior y trae el mismo `arranque`: el tablero la muestra como ausencia y no marca reinicio. El núcleo se reinició a las 01:54:04,7. Sus muestras: 01:54:03,42 con `publicadas` 8820; 01:54:05,57 con 8940 y el mismo `arranque` (la muestra del cierre ordenado); 01:54:06,81 con otro `arranque` (`1795064046806900690`) y 0; 01:54:16,81 con 687. En el tablero, la marca "nucleo" está a las 01:54:06, en la primera muestra del proceso nuevo, y la columna "arranque del proceso" de la tabla pasó a 01:54:06. El tramo que cruza el cambio va de 01:54:05,57 a 01:54:06,81: de 8940 a 0, una tasa negativa que `non_negative_derivative` descarta. En esta corrida no hubo tasa positiva falsa, porque la muestra de arranque del proceso nuevo llegó; aparece solo si esa muestra se pierde, como se explica en "Reinicios".)

(Segunda corrida, con la tabla calculada contra el presente y el tablero abierto con un rango histórico absoluto, el del corte de la primera corrida, de 01:56:30 a 02:01:00. Con MQTT activo, la fila `adaptador-mqtt-01` aparece activa, con "a few seconds ago". Con MQTT pausado de 02:36:32 a 02:37:48, a los 40 s, la misma fila con el mismo rango pasa a inactiva, con "a minute ago", aunque en ese rango MQTT publicaba. El núcleo se reinició a las 02:38:13,3: la muestra del cierre ordenado, a las 02:38:13,98, tiene `publicadas` 9960; la primera del proceso nuevo, a las 02:38:14,92, otro `arranque` (`1795066694922814989`) y 0; la siguiente, a las 02:38:24,93, 633. La marca "nucleo" quedó a las 02:38:14.)

(Latencia con una toma faltante, segunda corrida: con MQTT pausado de 02:38:52 a 02:39:13, la persistencia no publicó la ventana de `mqtt-01` de las 02:39:11. Sus puntos quedaron a las 02:39:01 y 02:39:21, a 20 s, y el panel corta la línea entre los dos.)

**17. Persistencia pausada.** Si la persistencia no escribe, ninguna métrica llega a InfluxDB:

```powershell
docker compose -p ensayo-a10-p3 pause persistencia
Start-Sleep 45
Invoke-RestMethod "http://127.0.0.1:8222/varz" | Select-Object now, connections
docker compose -p ensayo-a10-p3 unpause persistencia
```

(Pausa de 01:55:26 a 01:56:42. En el tablero, los cuatro componentes inactivos (A6, 6.5) y "NATS observado" en "a minute ago", mientras `/varz`, consultado desde la estación a las 01:56:13, respondía con 4 conexiones: la muestra de NATS envejece aunque NATS siga funcionando.)

**18. Corte de InfluxDB de 90 s (pedido 4 de Román).** Un bucle guarda cada 5 s el estado de los dos streams desde `/jsz`, con la hora de la estación, durante el corte y después del restablecimiento. Se registran aparte el instante en que vuelve `docker compose stop`, el instante en que vuelve `docker compose start` y el del primer 204 de `/ping`, que se consulta apenas vuelve `start` y después cada 100 ms:

```powershell
function J { $j = (Invoke-RestMethod "http://127.0.0.1:8222/jsz?streams=true").account_details.stream_detail; $t = $j | Where-Object name -eq TELEMETRIA; $m = $j | Where-Object name -eq METRICAS; "$(Get-Date -Format o),$($t.state.messages),$($t.state.bytes),$($m.state.messages),$($m.state.bytes),$($m.state.last_seq)" }
J
docker compose -p ensayo-a10-p3 stop influxdb
$corte = [DateTimeOffset]::Now
$durante = foreach ($i in 1..18) { Start-Sleep 5; J }
docker compose -p ensayo-a10-p3 start influxdb
$inicio = [DateTimeOffset]::Now
while ($true) { try { $r = Invoke-WebRequest "http://127.0.0.1:8086/ping" -UseBasicParsing -TimeoutSec 1; if ($r.StatusCode -eq 204) { break } } catch { }; Start-Sleep -Milliseconds 100 }
$ping = [DateTimeOffset]::Now
$despues = foreach ($i in 1..8) { Start-Sleep 5; J }
"corte $($corte.ToString('o')); start $($inicio.ToString('o')); ping 204 $($ping.ToString('o'))"
"-- durante"; $durante
"-- después"; $despues
```

(Segunda corrida, en PowerShell: corte de 02:40:36,033 a 02:42:08,026, 92,0 s, contados entre los retornos de `stop` y `start`. El primer 204 de `/ping` llegó a las 02:42:08,381, 355 ms después del retorno de `start`. Durante el corte, `TELEMETRIA` creció unos 300 eventos cada 5 s, hasta 5490 eventos y 1.416.579 bytes, y `METRICAS` unas 10 muestras cada 10 s, hasta 92 y 27.652 bytes. Después del restablecimiento, `/jsz` mostró a las 02:42:13,4 `TELEMETRIA` con 25 mensajes y `METRICAS` con 0, y en las observaciones siguientes `TELEMETRIA` entre 0 y 30 mensajes, que es el flujo vivo de las dos fuentes.)

(Primera corrida, con `curl` desde Git Bash: corte de 01:57:57,732 a 01:59:31,338, 93,6 s. El 204 de `/ping` llegó 77 ms después del retorno de `docker compose start`: es el intervalo entre ese retorno y el 204, no el tiempo de arranque de InfluxDB. `TELEMETRIA` llegó a 5610 eventos y 1.446.944 bytes y `METRICAS` a 92 y 27.686 bytes. Que los dos streams estaban en 0 a las 01:59:36,5 es una observación de `/jsz` a esa hora, no el instante exacto del vaciado.)

(Durante el corte, el tablero mostraba en cada panel el triángulo rojo con el error `dial tcp: lookup influxdb on 127.0.0.11:53: no such host`, "sin observación" en "Consulta a InfluxDB", "sin dato suficiente" en los de escritura (segunda corrida), "sin dato" en "NATS observado" y "No data" en la tabla y los gráficos. En la primera corrida, dos indicadores todavía decían "sin muestras de la persistencia" y "sin muestras en 24 h", que no es lo que pasaba, y se cambiaron.)

Después del drenaje, las muestras del corte están en su hora original y no hay ninguna ausencia mayor que el umbral. Los límites salen de los instantes de esta ejecución: desde 30 s antes del corte hasta 30 s después del 204, para incluir al menos una muestra anterior y una posterior y comprobar los dos bordes. Se cuentan las filas reales y se calcula la separación entre timestamps consecutivos; una consulta sin puntos informa 0 filas:

```powershell
$c0 = $corte.ToUnixTimeMilliseconds() * 1000000
$c1 = $ping.ToUnixTimeMilliseconds() * 1000000
$desde = $c0 - 30000000000
$hasta = $c1 + 30000000000
foreach ($c in "adaptador-modbus-01", "adaptador-mqtt-01", "nucleo", "persistencia") {
  $s = Q "SELECT arranque FROM contadores WHERE componente='$c' AND stream <> 'metricas' AND time >= $desde AND time <= $hasta"
  $t = @(); if ($s) { $t = @($s.values | ForEach-Object { [int64]$_[0] }) }
  $sep = 0; for ($i = 1; $i -lt $t.Count; $i++) { $d = ($t[$i] - $t[$i - 1]) / 1000000; if ($d -gt $sep) { $sep = $d } }
  $antes = @($t | Where-Object { $_ -lt $c0 }).Count
  $dentro = @($t | Where-Object { $_ -ge $c0 -and $_ -le $c1 }).Count
  $luego = @($t | Where-Object { $_ -gt $c1 }).Count
  "$c filas $($t.Count) (antes $antes, durante $dentro, después $luego), separación máxima $([string][math]::Round($sep)) ms"
}
```

(Segunda corrida: 15 filas por componente, 3 antes del corte, 9 durante y 3 después, con separación máxima de 10.002, 10.001, 10.001 y 10.004 ms. Con un componente inexistente, el mismo bloque informó 0 filas y separación 0. En la primera corrida, con otra consulta, también 15 muestras por componente en 150 s y separación máxima de 10.000 ms; las del núcleo dentro del corte: 01:58:06,8 a 01:59:26,8, una cada 10 s.)

(En el tablero, con el rango del corte de la segunda corrida: la franja de actividad sin intervalos vacíos, y en "Escritura por stream", barras de fallos comunes de `telemetria` en cada tramo del corte con la línea de 204 en 0. El tramo que termina a las 02:42:11 tiene 1 fallo y 28 escrituras 204, que no dicen cuál fue primero. El de las 02:42:21 tiene 0 fallos y 35 escrituras 204: es la evidencia de que la escritura de telemetría se reanudó. Que se drenó el atraso lo dice `/jsz`, no el tablero.)

**19. Una fuente nueva aparece sin cambiar el tablero.** Esta verificación prueba la extensibilidad del tablero: un punto escrito directo en InfluxDB, con una fuente que no existía, aparece con el mismo archivo. La integración completa de una fuente (adaptador, mapeo, núcleo y persistencia) la prueba A11.

```powershell
(Get-FileHash deployments\grafana\provisioning\dashboards\telemetria.json).Hash
$ns = [string]([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() * 1000000)
$linea = "telemetria,fuente=prueba-01,activo=equipo-a,variable=temperatura,unidad=°C valor=21.5 $ns"
Invoke-RestMethod -Method Post "http://127.0.0.1:8086/write?db=middleware&precision=ns" -Body ([Text.Encoding]::UTF8.GetBytes($linea))
Q "SHOW TAG VALUES FROM telemetria WITH KEY = fuente" | ForEach-Object { $_.values | ForEach-Object { $_[1] } }
(Get-FileHash deployments\grafana\provisioning\dashboards\telemetria.json).Hash
```

(Primera corrida, con `prueba-01`: escritura 204, la lista de fuentes pasó a `modbus-01`, `mqtt-01` y `prueba-01`, y en el tablero la variable "Fuente" ofrece `prueba-01` y el panel de temperatura muestra su punto, 21,5 °C, junto a las dos fuentes reales. Después de la revisión de Codex cambió `telemetria.json`, así que la segunda corrida repitió los comandos en PowerShell con `prueba-02`: la lista pasó a incluir `prueba-02`, y el hash SHA-256 del archivo fue el mismo antes y después, `DE3ABAD982C1359957699784A4CF972747F6EB40CBAF00ACD2C268716F419F6F`. Después de esa corrida, `telemetria.json` cambió solo en el texto de la descripción del panel ("un intervalo de dibujo sin muestras se ve como hueco"); con finales de línea LF, como lo guarda git, su hash es `205157ACBAE18AAF2E0ED2F033C557038DF41B433C55864602470368A9A5D803`. Los hashes de la verificación se calcularon sobre la copia de trabajo, que en esa corrida tenía finales CRLF: lo que comprueban es que el archivo no cambió entre antes y después de escribir el punto.)

Al terminar, `docker compose -p ensayo-a10-p3 down` detiene el ensayo y conserva sus volúmenes, y `docker compose up -d --wait` vuelve a levantar el entorno principal.
