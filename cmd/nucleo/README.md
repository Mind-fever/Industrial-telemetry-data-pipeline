# Núcleo de procesamiento (`cmd/nucleo`)

## Estado actual

**Qué es:** el procesador central del middleware. Recibe las lecturas de los adaptadores (`POST /lecturas`), les aplica el mapeo de su fuente y publica el evento canónico en el stream `TELEMETRIA` de NATS JetStream, con la identidad del evento en `Nats-Msg-Id`. Responde 204 con la confirmación de JetStream, 422 si la lectura no se puede transformar y 503 si la publicación falló. Al arrancar crea o actualiza `TELEMETRIA`: cola de trabajo en disco, deduplicación de 2 minutos y 64 MiB por defecto.

**Archivos:** `main.go`, `mapeo.go`, `transformar.go`, `servidor.go` y `publicador.go`, con sus pruebas y `testdata/`. Usa `internal/evento/` y los mapeos de `config/mapeos/`.

**Cómo se ejecuta:** es el servicio `nucleo` de `docker-compose.yml` (32 MiB sin swap, 0,25 núcleos), con los mapeos montados en solo lectura y el puerto en 127.0.0.1:8090. Arranca cuando NATS está sano. Desde la raíz del repositorio:

```powershell
docker compose up -d --build --wait
```

**Cómo se verifica:** la verificación 1 del registro son las pruebas unitarias (`go test ./cmd/nucleo ./internal/evento`). Las verificaciones 3 a 9 cubren la deduplicación, los rechazos, NATS caído, el pipeline completo, los mapeos y el stream lleno con su recuperación.

**Límites conocidos:**
- No reintenta ni tiene buffer propio: reintenta el adaptador, y el buffer es el stream.
- Un 503 sin confirmación es incierto: JetStream pudo haber guardado el evento. Pasados los 2 minutos de deduplicación, un reintento puede entrar como otra copia, que cae sobre el mismo punto de InfluxDB.
- Comprueba el formato de la unidad (no vacía, sin espacios, comas, signos igual ni barras invertidas) y su coherencia entre mapeos; que el símbolo sea el del SI se revisa al escribir el mapeo.

## Registro de verificación

Lo que sigue es el registro de la construcción y las verificaciones del núcleo, con las fechas y los resultados de cada corrida.

### A9. Núcleo de procesamiento

El núcleo recibe por HTTP las lecturas de los adaptadores, les aplica el mapeo de su fuente y publica el evento canónico en NATS JetStream (A4, 4.3 y 4.4; A5, 5.3 y 5.4). Responde 204 recién cuando JetStream confirmó la publicación, 422 si la lectura no se puede transformar y 503 si la publicación falló. No reintenta, no cambia el timestamp y no tiene buffer propio: el buffer es el stream. Consumir el stream y escribir en InfluxDB es de A10.

#### Qué se decidió

**Dueño del stream:** el núcleo crea o actualiza al arrancar el stream `TELEMETRIA`, porque sus propiedades son parte del contrato 204/503 con los adaptadores: cola de trabajo en disco, que rechaza lo nuevo al llenarse y deduplica por identidad durante 2 minutos (A4, 4.6). La persistencia (A10) solo crea su consumidor y nunca lo reconfigura. El tamaño máximo (`TELEMETRIA_MAX_BYTES`) es de 64 MiB por defecto: A10 lo fijó midiendo el crecimiento del stream durante un corte de InfluxDB y proyectándolo a 1 h, el corte máximo de diseño (`scripts/README.md`, verificación 22). En A9 era de 256 MiB, provisorio. Mientras no exista el consumidor, el stream solo crece.

**Identidad del mensaje:** cada publicación lleva el encabezado `Nats-Msg-Id` con la identidad de A5, 5.3, unida con dos puntos: `mqtt-01:compresor-2:presion:1794830400250000000`. Los nombres no admiten dos puntos (la validación de los mapeos lo exige), así que el separador no puede aparecer dentro de un campo. Con guion, `a-b` más `c` y `a` más `b-c` darían el mismo texto.

**Respuestas:**

| Código | Cuándo | Contador |
|---|---|---|
| 204 | JetStream confirmó un evento nuevo | `publicadas` |
| 204 | JetStream reconoció el `Nats-Msg-Id` como repetido | `duplicadas` |
| 422 | Lectura ilegible o incompleta, timestamp no entero, fuente u origen sin mapeo, resultado no finito, timestamp fuera del rango de InfluxDB | `rechazadas` |
| 503 | El stream está lleno | `rechazos_stream` |
| 503 | Cualquier otro fallo de publicación; la causa queda en el log | `fallos_publicacion` |

**Qué significa un 503:** con el stream lleno, JetStream respondió que no guardó el evento. Si no llega la confirmación en 1 s, o la conexión se cierra mientras se la espera, el resultado es incierto: JetStream pudo haberlo guardado. Si el núcleo sabe que está desconectado de NATS, el intento no salió. En todos los casos el adaptador reintenta con la misma lectura y por lo tanto con el mismo `Nats-Msg-Id`: dentro de los 2 minutos, JetStream lo reconoce como duplicado; fuera de esa ventana puede entrar otra copia, y en A10 las dos escrituras caen sobre el mismo punto de InfluxDB. Un 204 por duplicado reconoce una publicación anterior, no prueba que el mensaje siga en el stream.

**Sin reintentos propios:** nats.go v1.47.0 reintenta dos veces una publicación que no encontró stream; el núcleo lo apaga, porque el que reintenta es el adaptador. También se apaga el buffer de reconexión de nats.go, que podría enviar una publicación después de que el núcleo ya respondió 503.

**Mapeos:** un YAML por fuente en `config/mapeos/`, leído al arrancar. El núcleo no arranca si falla alguna de las tres reglas de A5, 5.4 (una entrada por origen, un origen por activo y variable, una unidad por variable en todos los archivos), si un nombre no respeta el alfabeto de A5, 5.3, si falta la unidad o tiene espacios, comas, signos igual o barras invertidas (la barra es el carácter de escape del formato de escritura de InfluxDB), si falta un campo (un factor o un desplazamiento ausente no vale cero), si hay un campo desconocido, o si el factor es cero o no es finito. Que la unidad sea el símbolo del SI que corresponde no lo comprueba el programa: se revisa al escribir el mapeo. Lo que sí comprueba es que cada variable tenga la misma unidad en todos los mapeos.

**Unidades de la fuente Modbus simulada:** temperatura en décimas de °C, velocidad en rpm y energía acumulada en Wh. El mapeo las lleva a °C, rad/s (factor 2π/60) y J (factor 3600). Los activos son `equipo-1` a `equipo-10`, porque el simulador no dice qué máquina es cada dispositivo.

**Recursos:** 32 MiB de memoria sin swap, 0,25 núcleos y `GOMEMLIMIT` de 28 MiB (A4, 4.7). El puerto se publica solo en la estación, en 127.0.0.1:8090 (8080 está ocupado por otro programa en la estación de trabajo), para inyectar lecturas conocidas. Adentro de la red, los adaptadores usan `nucleo:8080`.

#### Archivos

| Archivo | Contenido |
|---|---|
| `main.go` | Arranque en orden (mapeos, NATS, stream, HTTP), estado de la conexión, contadores al log |
| `mapeo.go` | Carga y validación de los mapeos |
| `transformar.go` | De lectura a evento |
| `servidor.go` | Contrato HTTP y contadores |
| `publicador.go` | Stream, publicación con `Nats-Msg-Id` y clasificación de los fallos |
| `../../internal/evento/` | El evento canónico y su identidad, que también usa A10 |
| `../../config/mapeos/` | Mapeos de `modbus-01` y `mqtt-01` |
| `testdata/` | Mapeo con el ejemplo literal de A5 y un caso inválido por carpeta |

#### Cómo se verifica

Los comandos son de PowerShell y se corren desde la raíz del repositorio, con Docker Desktop abierto. Entre paréntesis, lo que se obtuvo el 18/11/2026.

**1. Pruebas unitarias.**

```powershell
go test ./cmd/nucleo ./internal/evento
```

Incluyen los dos ejemplos de A5, 5.6 con un mapeo de prueba que tiene la entrada literal (`horno-1`, 23,5 °C, `Nats-Msg-Id` `modbus-01:horno-1:temperatura:1794830400000000000`), el mapeo desplegado (`equipo-1`), que los mapeos cubren los 60 orígenes que producen las configuraciones de los adaptadores, cada mapeo inválido y que el handler no responde antes de la confirmación. (Todas pasan.)

**2. Funciones auxiliares para las verificaciones siguientes.** Se pegan una vez en la sesión de PowerShell:

```powershell
function Enviar($cuerpo) { try { (Invoke-WebRequest -UseBasicParsing -Method Post -Uri http://127.0.0.1:8090/lecturas -Body $cuerpo -ContentType 'application/json').StatusCode } catch { [int]$_.Exception.Response.StatusCode } }
function Mensajes { ((Invoke-RestMethod "http://127.0.0.1:8222/jsz?streams=true").account_details.stream_detail | Where-Object name -eq TELEMETRIA).state.messages }
```

**3. Deduplicación.** Solo NATS y el núcleo, para que ningún adaptador cambie la cuenta. La lectura usa la hora actual, así la identidad es nueva en cada corrida:

```powershell
docker compose up -d --build --wait nats nucleo
```

```powershell
$ts = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() * 1000000
$lectura = '{"fuente":"mqtt-01","origen":"planta/linea1/compresor-2:presion_bar","valor":1.25,"timestamp":' + $ts + '}'
$otra = '{"fuente":"mqtt-01","origen":"planta/linea1/compresor-2:presion_bar","valor":1.25,"timestamp":' + ($ts + 1) + '}'
$m0 = Mensajes; Enviar $lectura; $m1 = Mensajes; Enviar $lectura; $m2 = Mensajes; Enviar $otra; $m3 = Mensajes
"incrementos: +$($m1 - $m0) +$($m2 - $m1) +$($m3 - $m2)"
```

(Tres 204 e incrementos +1, +0, +1. El contador `duplicadas` del log sube a 1.)

El mensaje guardado, con su encabezado:

```powershell
docker compose run --rm nats-box nats stream get TELEMETRIA --last-for telemetria.mqtt-01
```

(`Nats-Msg-Id: mqtt-01:compresor-2:presion:1795032205913000001` y el evento con `"valor":125` y el mismo timestamp.)

**4. Rechazos definitivos.**

```powershell
Enviar '{"fuente":"mqtt-01","origen":"planta/linea1/compresor-1:vibracion","valor":3,"timestamp":1}'
Enviar '{"fuente":"mqtt-01","origen":"planta/linea1/compresor-2:presion_bar","valor":1.25,"timestamp":1.7948304e18}'
```

(422 y 422. El log dice "el origen ... no tiene entrada en el mapeo de mqtt-01" y "cannot unmarshal number 1.7948304e18 ... of type int64".)

**5. NATS caído.** Con NATS detenido, el núcleo responde 503 sin esperar, y la misma lectura, con el mismo timestamp, se acepta después de la reconexión:

```powershell
$caida = '{"fuente":"modbus-01","origen":"holding:0","valor":235,"timestamp":' + ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() * 1000000) + '}'
docker compose stop nats
Enviar $caida
docker compose start nats
Start-Sleep 8
Enviar $caida
```

(503 en menos de medio segundo, con "sin conexión con NATS, no salió" en el log, y 204 después de "NATS reconectado". Repetida por Santiago el 18/11/2026 con la misma variable, como está escrita arriba: 503 y 204.)

**6. Pipeline completo.**

```powershell
docker compose up -d --build --wait
$a = Mensajes; Start-Sleep 10; $b = Mensajes; "mensajes en 10 s: $($b - $a)"
docker compose logs nucleo --tail 3
```

(630 mensajes en 10 s, compatible con la carga nominal de 30 lecturas por segundo por fuente. Sin rechazos ni fallos. Es una comprobación funcional, no una medición de rendimiento, que es de la Fase IV.)

**7. Una cuarta medición MQTT sin mapeo** (pendiente de A8). Se detiene el simulador para que la cuenta no cambie por otras publicaciones:

```powershell
docker compose stop simulador-mqtt
function DeMqtt { docker compose run --rm nats-box nats stream subjects TELEMETRIA telemetria.mqtt-01 --json 2>$null | ConvertFrom-Json | ForEach-Object { $_.'telemetria.mqtt-01' } }
$antes = DeMqtt
'{"ts":"' + (Get-Date).ToString("yyyy-MM-ddTHH:mm:ss.fffzzz") + '","presion_bar":1.1,"temperatura_c":41.5,"en_marcha":true,"vibracion_mm_s":2.5}' | docker compose exec -T mosquitto mosquitto_pub -V 5 -q 1 -t planta/linea1/compresor-1 -s
Start-Sleep 3; "nuevos: $((DeMqtt) - $antes)"
docker compose logs nucleo --tail 3
docker compose start simulador-mqtt
```

(3 mensajes nuevos, un 422 para `planta/linea1/compresor-1:vibracion_mm_s` en el núcleo y `rechazadas=1` en el adaptador.)

**8. Mapeo inválido.** Se monta la carpeta del caso y se apunta `MAPEOS` a ella. No hace falta NATS: los mapeos se validan primero.

```powershell
docker compose run --rm --no-deps -v "${PWD}/cmd/nucleo/testdata/invalidos/unidad-distinta:/etc/caso:ro" -e MAPEOS=/etc/caso nucleo
```

(Termina con código 1: "la variable temperatura tiene unidad °C en f-1.yaml (origen holding:0) y K en f-2.yaml (origen t:temp)". Con `sin-desplazamiento`: "falta el desplazamiento (si no hay, se escribe 0)".)

**9. Stream lleno y recuperación.** En un entorno de ensayo aparte (`-p ensayo-a9`), con volumen propio, para no tocar el stream del entorno principal. Se baja primero el entorno principal, porque usan los mismos puertos, y se levanta solo la fuente Modbus con un stream de 1 MiB:

```powershell
docker compose down
$env:TELEMETRIA_MAX_BYTES = "1048576"
docker compose -p ensayo-a9 up -d --build --wait nats nucleo simulador-modbus adaptador-modbus
```

A unos 8 KB por segundo se llena en algo más de 2 minutos. Con el stream lleno:

```powershell
Enviar ('{"fuente":"modbus-01","origen":"holding:0","valor":235,"timestamp":' + ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() * 1000000) + '}')
docker compose -p ensayo-a9 logs nucleo --tail 3
docker compose -p ensayo-a9 logs adaptador-modbus --tail 2
```

(4001 mensajes y 1.048.502 bytes, primera secuencia 1. La petición da 503; el log dice "stream lleno ... err_code=10077 description=maximum bytes exceeded" y `rechazos_stream` sube; en el adaptador, `enviadas` queda en 4001 y `pendientes` crece, 799 a los 50 s, sin descartes.)

Se sube el tamaño y se recrea el núcleo, que actualiza el stream al arrancar:

```powershell
$env:TELEMETRIA_MAX_BYTES = "268435456"
docker compose -p ensayo-a9 up -d --wait nucleo
Start-Sleep 25
docker compose -p ensayo-a9 logs adaptador-modbus --tail 2
```

(El adaptador entrega lo retenido: `pendientes` vuelve a 30, que es la consulta en curso, y `enviadas` sube a 5970. El stream tiene 6060 mensajes con primera secuencia 1: los 4001 aceptados antes siguen ahí.)

Al terminar, `docker compose -p ensayo-a9 down` detiene el ensayo y conserva su volumen como evidencia. `docker compose -p ensayo-a9 down -v` lo borra.
