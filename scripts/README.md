# A10, paso 4. Scripts de medición y capacidades de los streams

Scripts de PowerShell (Windows PowerShell 5.1) para registrar cada corrida y dimensionar los dos streams. Los usan las verificaciones de A10 y las corridas de la Fase IV: A11 (`docs/validation/functional-tests/`), A12 (`resilience-tests/`) y A13 (`metrics-analysis/`). Las verificaciones de este paso no son ensayos formales: comprueban las herramientas y el dimensionamiento, y su evidencia queda en `docs/validation/a10-herramientas/`.

## Qué se decidió

**Una carpeta por corrida:** `nueva-corrida.ps1` crea `AAAA-MM-DD_HHMMSS-escenario` dentro de la carpeta de la actividad y devuelve su ruta. Todos los scripts de la corrida reciben esa misma ruta con `-Carpeta` y guardan ahí sus propios archivos. Ninguno sobrescribe: si un archivo que va a escribir ya existe, se detiene con un aviso antes de tocarlo. Una repetición del ensayo usa otra carpeta. Cada archivo de salida tiene un solo escritor por corrida: `medir-capacidad.ps1` y `observar-streams.ps1` escriben los dos `streams.csv` y `consumidores.csv`, así que en una carpeta va uno u otro. La protección contra sobrescritura no cubre dos scripts lanzados a la vez sobre el mismo archivo. Las verificaciones 22 y 23 comparten carpeta porque escriben archivos distintos.

**Proyecto Compose:** los scripts que miran contenedores reciben `-Proyecto` y los identifican por su etiqueta de proyecto, así no se confunden con los de otro proyecto que tenga los mismos servicios. `/jsz` (8222) y `/ping` (8086) se consultan en puertos fijos de la estación: antes de registrar datos, cada script comprueba que esos puertos los publica el contenedor del proyecto elegido y no otro (`Comprobar-Puertos`).

**Sin observación no hay resultado:** si falta una observación (un comando de Docker falló, no existe el stream o el consumidor, falta un campo, falta una lectura de un contador), el resultado es "sin observación" o "inconcluso", nunca un cero ni un "cumple". Después de cada comando de Docker que produce evidencia o cambia el estado se comprueba su código de salida.

**Hora:** todo se registra con la hora de la estación, con milisegundos y zona horaria (`2026-11-19T04:02:47.427-03:00`), para poder ordenar en una sola línea de tiempo lo que sale de archivos distintos. Los decimales de los CSV van con punto.

| Script | Qué hace | Archivos |
|---|---|---|
| `comun.ps1` | Funciones compartidas: `Q` consulta InfluxDB con `epoch=ns` (timestamps como enteros de nanosegundos), `Leer-Jsz`, `Observar-Streams`, `Comprobar-Puertos`, `Ejecutar-Nativo` y `Exigir-Exito` (comandos nativos y su código de salida), `Calcular-Capacidad` y `Evaluar-Rechazos` | |
| `nueva-corrida.ps1` | Crea la carpeta de la corrida | |
| `configuracion-efectiva.ps1` | Guarda la configuración efectiva y la compara con lo decidido (A4, 4.6 y 4.7; A9; A10). Registra si el tablero estaba abierto o cerrado (parámetro obligatorio): A13 mide con el tablero cerrado como condición base | `jetstream.json`, `contenedores.csv`, `corrida.txt`, `comprobacion.txt` |
| `muestrear-recursos.ps1` | `docker stats` cada intervalo, con la hora y el estado de cada contenedor, y los eventos `oom` de Docker durante toda la corrida | `recursos.csv`, `muestras-ausentes.csv`, `estado-inicio.csv`, `estado-fin.csv`, `eventos-oom.jsonl`, `eventos-oom.csv`, `cobertura-oom.txt` |
| `observar-streams.ps1` | Estado de los streams y de sus consumidores desde `/jsz`, cada intervalo: la observación externa a InfluxDB | `streams.csv`, `consumidores.csv` |
| `medir-capacidad.ps1` | Corte de InfluxDB de N minutos, crecimiento de los dos streams y regla de capacidad | `streams.csv`, `consumidores.csv`, `capacidad.csv`, `subjects.csv`, `carga.csv`, `nucleo.log`, `capacidad.txt` |
| `hitos-corte.ps1` | Restablece InfluxDB y registra los hitos de la recuperación | `hitos.csv`, `sondeo.csv`, `persistencia.log`, `hitos.txt` |

**Configuración efectiva:** `comprobacion.txt` tiene una línea OK o DIFERENCIA por valor: retención, almacenamiento, política al llenarse, ventana de duplicados y capacidad de cada stream; confirmación explícita, espera de 30 s, 500 sin confirmar y entregas sin límite de cada consumidor; memoria, swap, CPU y `GOMEMLIMIT` de cada contenedor del middleware y de Grafana; y los servicios esperados contra los encontrados ("DIFERENCIA: falta nucleo"). `contenedores.csv` guarda además la imagen con su digest y su ID de imagen (el ID identifica también una imagen construida en la estación), el estado, los reinicios y la terminación por memoria. Recomendación (2) de Román al aprobar A5 y A6.

**Recursos:** `docker stats` da el porcentaje de CPU relativo a un núcleo: 100 % es un núcleo entero y puede pasar de 100. La columna `cpu_pct_100_es_un_nucleo` lo dice en el nombre, y `limite_cpu_pct_100_es_un_nucleo` pone al lado el límite del contenedor en la misma unidad (25 para 0,25 núcleos). Cada fila guarda el dato crudo de Docker (`cpu_texto`, `memoria_texto`) y el estado del contenedor en esa muestra: uno detenido aparece con 0 B y 0 procesos, y con el estado se puede calcular el consumo de un servicio mientras corría (solo las filas en ejecución) y el del entorno durante todo el escenario (todas las filas), cada uno con su denominador. Una toma en que `docker stats` falla queda en `muestras-ausentes.csv`, con hora y causa, y el muestreo sigue. Cada toma hace `docker inspect` y `docker stats`, así que el período real entre muestras es el intervalo pedido más unos 6 s. Los eventos `oom` se leen mientras ocurren, con un proceso propio (el registro de eventos de Docker es corto y se llena con los chequeos de salud); cada evento queda con el ID, el nombre y el proyecto del contenedor afectado, también si no es del proyecto. Si ese proceso termina antes que la corrida, `cobertura-oom.txt` dice "cobertura OOM incompleta" y desde cuándo: un cero de eventos sin observador no dice nada.

**Capacidad (A4, 4.6):** `medir-capacidad.ps1` detiene InfluxDB y toma las dos lecturas de la tabla con la base detenida: la primera ya dentro del corte y la última antes de restablecerla (después el stream se vacía en segundos y el margen saldría falso). Entre las dos observa los streams cada 10 s, con las dos fuentes y las métricas activas. La regla es una fórmula: ocupación inicial + 1,10 × crecimiento proyectado para 1 h ≤ capacidad (1 h es el corte máximo de diseño, decisión propia). La capacidad libre al final del corte proyectado es 100 × (capacidad − ocupación inicial − crecimiento proyectado) / capacidad, y la demanda es la ocupación inicial más el crecimiento. La salida distingue la capacidad desplegada (la que tiene hoy el stream) de la candidata (la que se quiere fijar, 64 y 16 MiB por defecto). `capacidad.csv` guarda, por stream, las dos lecturas usadas (hora, bytes y mensajes), el tiempo entre ellas y el cálculo; `subjects.csv`, los eventos guardados por fuente en cada lectura, con el instante en que empezó y terminó la consulta (nats-box tarda unos segundos); `carga.csv`, los eventos por segundo de `modbus-01` y `mqtt-01`, que se exigen las dos. El script deja InfluxDB detenida para que `hitos-corte.ps1` la restablezca sobre la misma carpeta.

**Rechazos en la medición:** el núcleo escribe su contador `rechazos_stream` cada 10 s. Hace falta una lectura anterior o igual al comienzo de la ventana medida y otra posterior o igual a su final, las dos del mismo arranque del núcleo (el contador vuelve a cero al reiniciarse). Si falta alguna, la corrida es "inconclusa para dimensionar". Si hubo un incremento y el intervalo entre las dos lecturas es más amplio que la ventana, no se sabe en qué tramo ocurrió, y se informa así. Hubo rechazos, faltó una fuente, InfluxDB volvió antes de la última lectura o falló un comando: la corrida no sirve para decidir. Ese control mira el núcleo: no acredita por sí solo que `METRICAS` haya admitido todas sus publicaciones (cada componente cuenta las suyas en `metricas_no_publicadas`).

**Hitos de la recuperación (para A12):** cada uno con su evidencia. La observación empieza antes de restablecer la base, porque la persistencia puede escribir antes de que `/ping` responda.

| Hito | Evidencia |
|---|---|
| Se leyó la secuencia objetivo | `/jsz`: última secuencia de `TELEMETRIA`, leída antes de ordenar el restablecimiento. Delimita el atraso hasta esa lectura |
| La base volvió a responder | Primer 204 de `/ping`, consultado apenas vuelve `start` y después cada 100 ms |
| Telemetría volvió a escribirse | Primer 204 de telemetría después del fallo, en el log de la persistencia (`lote.go`, `confirmar`), con el instante que le pone Docker (UTC, nanosegundos), pasado a la hora local. El log se delimita desde antes del restablecimiento |
| Primer avance del piso de confirmación | `/jsz`: el piso de confirmación del consumidor `persistencia` sube. Es una observación de JetStream, posterior al 204, y un mensaje viejo pendiente puede frenarlo |
| El consumidor alcanzó la secuencia objetivo | `/jsz`, sondeo cada 500 ms: primera lectura con el piso de confirmación mayor o igual que la secuencia objetivo. El cruce cae entre esa lectura y la anterior, y las dos quedan registradas. Si la primera lectura ya la encuentra alcanzada, lo dice |

Si no existe el stream `TELEMETRIA` o el consumidor `persistencia`, o falta `ack_floor.stream_seq` o `state.last_seq`, la lectura queda "sin observación" (un 0 explícito es válido) y no se emite el hito. Un `docker compose start` fallido invalida ese intento de recuperación: el script lo registra y termina con código 1. `hitos.csv` ordena los hitos por instante, así queda el orden observado. Que se persistió todo el conjunto no lo afirma este script: lo comprueba A12 por identidades, valor, unidad y timestamp. Los instantes del log salen del reloj de Docker Desktop, que se sincroniza con el de la estación; los demás, del reloj de la estación.

## Cómo se verifica

Verificaciones de herramientas y dimensionamiento de A10, en el proyecto de ensayo `ensayo-a10-p4`, con volúmenes propios y el entorno principal bajado. Comandos corridos en Windows PowerShell 5.1, desde la raíz del repositorio. Corridas del 19/11/2026, horas de la estación (-03:00). Las verificaciones 20 a 24 se corrieron con la primera versión de los scripts; las correcciones de la revisión de Codex se probaron después con pruebas cortas (al final), sin repetir el corte largo. Los CSV y logs de cada corrida quedan como salieron.

```powershell
docker compose stop
```

```powershell
docker compose -p ensayo-a10-p4 up -d --build --wait
```

**20. Configuración efectiva.** Con la capacidad desplegada de hoy (64 MiB), la comprobación nominal da 0 diferencias. Para ver una diferencia marcada, se le pasa al verificador otra capacidad esperada, en una carpeta propia:

```powershell
$c = .\scripts\nueva-corrida.ps1 -Base docs\validation\a10-herramientas -Escenario configuracion
.\scripts\configuracion-efectiva.ps1 -Carpeta $c -Proyecto ensayo-a10-p4 -Tablero cerrado
.\scripts\configuracion-efectiva.ps1 -Carpeta $c -Proyecto ensayo-a10-p4 -Tablero cerrado
$n = .\scripts\nueva-corrida.ps1 -Base docs\validation\a10-herramientas -Escenario configuracion-prueba-negativa
.\scripts\configuracion-efectiva.ps1 -Carpeta $n -Proyecto ensayo-a10-p4 -Tablero cerrado -TelemetriaMaxBytes 268435456
```

(Primera corrida, carpeta `2026-11-19_040328-configuracion`, con el stream todavía en 256 MiB: la única línea marcada fue `DIFERENCIA TELEMETRIA capacidad (bytes) esperado 67108864 observado 268435456`, y la segunda llamada sobre la misma carpeta se detuvo sin sobrescribir: "El archivo ...\jetstream.json ya existe y no se sobrescribe". Después de fijar 64 MiB y recrear el núcleo, la carpeta `2026-11-19_044005-configuracion-64mib` dio 0 diferencias. La prueba negativa de hoy, carpeta `2026-11-19_051104-configuracion-prueba-negativa`, marcó `DIFERENCIA TELEMETRIA capacidad (bytes) esperado 268435456 observado 67108864`. `corrida.txt` registra el tablero cerrado, la revisión de git y Docker 27.5.1 con 12 CPU y 7,61 GiB.)

**21. Recursos y un OOM ajeno al proyecto.** Se muestrea 60 s y, a los 20 s, se lanza un contenedor externo con 6 MiB y sin swap que agota su memoria:

```powershell
$c = .\scripts\nueva-corrida.ps1 -Base docs\validation\a10-herramientas -Escenario recursos-oom
Start-Process powershell.exe -ArgumentList '-NoProfile', '-File', '.\scripts\muestrear-recursos.ps1', '-Carpeta', $c, '-Proyecto', 'ensayo-a10-p4', '-DuracionSegundos', '60' -NoNewWindow
Start-Sleep 20
$id = docker run -d --name oom-prueba-a10 -m 6m --memory-swap 6m alpine:3.24.4@sha256:f59abe656b692d901e184be3445e084786602108599d2a51d229c0f5a48c71bf sh -c "tail /dev/zero"
Start-Sleep 50
docker inspect -f '{{.State.OOMKilled}} {{.State.ExitCode}}' $id
Import-Csv (Join-Path $c eventos-oom.csv) | Where-Object id -eq $id
docker rm $id
```

(Carpeta `2026-11-19_040354-recursos-oom`, con la primera versión del script. El contenedor externo terminó con `OOMKilled` verdadero y salida 137. `eventos-oom.csv` tiene un solo evento, con el ID de ese contenedor, nombre `oom-prueba-a10`, sin proyecto y `del_proyecto` "no". `recursos.csv` tiene 8 muestras en 60 s, con el límite al lado de la CPU: 25 en los componentes propios, 50 en NATS e InfluxDB y 100 en Grafana. La imagen del contenedor externo es la base del `Dockerfile`, fijada por digest; Docker la descargó porque no estaba guardada con esa referencia. En la corrida, el contenedor se lanzó desde Git Bash con el mismo comando.)

**22 y 23. Corte de InfluxDB de 10 minutos: capacidad e hitos.** Una sola carpeta para los dos. El muestreo de recursos corre en paralelo para registrar la memoria de NATS. Con la capacidad de hoy, el comando nominal no necesita `-TelemetriaMaxBytes`:

```powershell
$c = .\scripts\nueva-corrida.ps1 -Base docs\validation\a10-herramientas -Escenario corte-capacidad
.\scripts\configuracion-efectiva.ps1 -Carpeta $c -Proyecto ensayo-a10-p4 -Tablero cerrado
Start-Process powershell.exe -ArgumentList '-NoProfile', '-File', '.\scripts\muestrear-recursos.ps1', '-Carpeta', $c, '-Proyecto', 'ensayo-a10-p4', '-DuracionSegundos', '780', '-IntervaloSegundos', '10' -NoNewWindow
Start-Sleep 10
.\scripts\medir-capacidad.ps1 -Carpeta $c -Proyecto ensayo-a10-p4 -Minutos 10
.\scripts\hitos-corte.ps1 -Carpeta $c -Proyecto ensayo-a10-p4
```

(Carpeta `2026-11-19_042022-corte-capacidad`, con la primera versión de los scripts y `TELEMETRIA` todavía en 256 MiB, por eso esa corrida usó `-TelemetriaMaxBytes 268435456`: 0 diferencias. InfluxDB se detuvo a las 04:20:38,535. Esa versión tomó la primera lectura de `capacidad.csv` antes del `stop` (04:20:36,247) y comparó contra la capacidad desplegada, 256 MiB; tampoco guardó por separado los instantes de las lecturas por subject. Por eso la cifra de la decisión es un cálculo posterior, a partir de `streams.csv`, con la primera y la última fila tomadas con InfluxDB detenida, sin modificar los archivos de la corrida.)

| Stream | Primera fila (04:20:38,549): bytes / mensajes | Última fila (04:30:43,195): bytes / mensajes | Bytes por segundo (604,646 s) | Crecimiento proyectado para 1 h | Necesario (inicial + 1,10 × crecimiento) |
|---|---|---|---|---|---|
| `TELEMETRIA` | 7.905 / 30 | 9.375.550 / 36.330 | 15.492,8 | 55.773.993 B (53,19 MiB) | 61.359.298 B (58,52 MiB) |
| `METRICAS` | 0 / 0 | 186.017 / 612 | 307,6 | 1.107.526 B (1,06 MiB) | 1.218.279 B (1,16 MiB) |

(El cálculo que hizo el script en la corrida, con la primera lectura antes del `stop`, dio 53,03 y 58,33 MiB para `TELEMETRIA`; queda en `capacidad.csv`. Carga observada, por subject del stream: `modbus-01` 29,976 eventos/s y `mqtt-01` 29,949. Rechazos por stream lleno en el núcleo: 0 en las 61 líneas de su log durante la medición; esa versión del script no exigía una lectura a cada lado de la ventana, que la versión corregida sí exige.)

**Decisión:** `TELEMETRIA` pasa a 64 MiB (67.108.864 B): 61.359.298 ≤ 67.108.864. Con 53,19 MiB proyectados y 7.905 B de ocupación inicial, 64 MiB dejan libre un 16,9 % de la capacidad al final de un corte de 1 h, o sea que superan a la demanda en un 20,3 %. `METRICAS` queda en 16 MiB: 1,16 MiB necesarios. Se cambiaron los dos valores por defecto, `docker-compose.yml` y `cmd/nucleo/main.go`, para que el núcleo fuera de Compose tampoco cree el stream con 256 MiB. Al recrear el núcleo del ensayo, NATS aceptó bajar la capacidad (verificación 20, segunda carpeta). La memoria de NATS tuvo un máximo observado durante la corrida de 69,8 MiB (límite 192 MiB), a las 04:31:31, después de alcanzar la secuencia objetivo; su CPU llegó a 6,9 % de un núcleo (límite 50). Ningún evento `oom`.

(Hitos, de `hitos.csv`, en el orden observado:)

| Instante | Hito | Evidencia |
|---|---|---|
| 04:30:45,064 | Se leyó la secuencia objetivo: 112.980 (piso de confirmación 76.530) | `/jsz` |
| 04:30:45,928 | Volvió `docker compose start` | Reloj de la estación |
| 04:30:45,954 | La base volvió a responder, 27 ms después del retorno de `start` | Primer 204 de `/ping` |
| 04:30:48,548 | Telemetría volvió a escribirse | Log de la persistencia, instante de Docker |
| 04:30:50,833 | Primer avance del piso de confirmación, de 76.530 a 87.070 (lectura anterior: 04:30:50,321) | `/jsz` |
| 04:30:52,433 | El consumidor alcanzó la secuencia objetivo: piso 113.400; el cruce cae entre 04:30:51,920 y esta lectura | `/jsz` |

(Seguimos el atraso acumulado hasta la secuencia 112.980, leída antes de ordenar el restablecimiento. Los 2,594 s entre el primer 204 de `/ping` y el primer 204 de telemetría son compatibles con la demora de 2 s que la persistencia le pide a JetStream antes de reentregar (paso 1), pero el ensayo no separa la espera, la obtención del lote y la escritura. Los 2,285 s siguientes terminan en la primera observación del avance del piso de confirmación, que solo sube cuando se confirma el mensaje pendiente más viejo; el avance pudo ocurrir antes, entre esa lectura y la anterior. Que se persistió todo el conjunto no lo afirma esta verificación: lo comprueba A12 por identidades.)

**24. Dos eventos separados por 1 ns.** Se eligen dos timestamps nuevos de la corrida, a 1 ns, con dígitos debajo del milisegundo, que no pueden coincidir con lecturas del simulador (milisegundos enteros). El bloque falla si ya hay puntos en esos instantes o si uno de los dos pares (timestamp, valor) no coincide, así se puede reutilizar en A11:

```powershell
. .\scripts\comun.ps1
$t1 = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() * 1000000 + 123457
$t2 = $t1 + 1
$filtro = "fuente='modbus-01' AND activo='equipo-1' AND variable='temperatura' AND time >= $t1 AND time <= $t2"
$previos = Q "SELECT valor FROM telemetria WHERE $filtro"
if ($previos) { throw "Hay $(@($previos.values).Count) puntos previos en esos instantes: elegir otro par" }
foreach ($p in @(@($t1, 235), @($t2, 236))) {
    $cuerpo = '{"fuente":"modbus-01","origen":"holding:0","valor":' + $p[1] + ',"timestamp":' + $p[0] + '}'
    $codigo = (Invoke-WebRequest -UseBasicParsing -Method Post -Uri http://127.0.0.1:8090/lecturas -Body $cuerpo -ContentType 'application/json').StatusCode
    if ($codigo -ne 204) { throw "La lectura $($p[0]) recibió $codigo" }
}
Start-Sleep 3
$encontrados = Q "SELECT valor FROM telemetria WHERE $filtro"
$filas = @(); if ($encontrados) { $filas = @($encontrados.values) }
$esperado = @(@($t1, 23.5), @($t2, 23.6))
if ($filas.Count -ne 2) { throw "Se esperaban 2 puntos y hay $($filas.Count)" }
for ($i = 0; $i -lt 2; $i++) {
    $ts = [int64]$filas[$i][0]; $v = [double]$filas[$i][1]
    if ($ts -ne $esperado[$i][0] -or [math]::Abs($v - $esperado[$i][1]) -ge 1e-9) { throw "El par $i no coincide: $ts $v" }
    "par $($i + 1): $ts $([string]$v) coincide"
}
```

(Carpeta `2026-11-19_044055-consulta-1ns`, con la salida de la primera versión del bloque en `salida.txt`: 0 puntos previos, dos 204 y los dos pares exactos, `1795074055355123457` con 23,5 y `1795074055355123458` con 23,6, timestamps leídos como Int64. El registro 0 de `modbus-01` va a `equipo-1`, `temperatura`, factor 0,1. El bloque de arriba, que falla en lugar de informar, se probó en la revisión: con un par nuevo pasó, y con el par `1795074055355123457`, que ya tenía puntos, falló con "Hay 2 puntos previos en esos instantes".)

Al terminar, `docker compose -p ensayo-a10-p4 down` detiene el ensayo y conserva sus volúmenes, y `docker compose up -d --build --wait` vuelve a levantar el entorno principal: el núcleo nuevo baja `TELEMETRIA` a 64 MiB.

**Una corrida de las verificaciones 22 y 23 falló y se descartó:** `medir-capacidad.ps1` leía el log del núcleo con `2>&1`, y en PowerShell 5.1, con `ErrorActionPreference` en `Stop`, cada línea de la salida de errores se vuelve un error que corta el script (el log de los componentes sale por ahí). Los scripts leen ahora los logs con `Ejecutar-Nativo` (`comun.ps1`), que además decodifica en UTF-8: sin eso, "respondió" llegaba como "respondi├│" y no se encontraba el primer 204. La carpeta de esa corrida, incompleta, se borró, y una prueba de 1 minuto fuera del repositorio confirmó la cadena antes de repetir.

## Pruebas de la revisión de Codex

Pruebas cortas de cada corrección, en PowerShell 5.1, sin repetir el corte largo. Para provocar un comando de Docker fallido se antepuso al `PATH` un `docker.cmd` de prueba (fuera del repositorio) que hace fallar una sola llamada y pasa las demás al Docker real.

| Corrección | Prueba | Resultado | Carpeta |
|---|---|---|---|
| Capacidad con ocupación inicial distinta de cero | `Calcular-Capacidad` con 1 MiB inicial, 15.445,5 B/s, 1 h, 1,10 y 64 MiB | necesario 62.212.756 B y libre 15,5814 %, igual al cálculo a mano | `2026-11-19_050655-revision-codex`, `prueba-funciones.txt` |
| Rechazos sin las dos lecturas | `Evaluar-Rechazos` con lecturas inventadas: ninguna, solo anterior, solo posterior, las dos, reinicio del núcleo | inconcluso en los tres primeros y con reinicio; 0 o 3 rechazos con las dos, y con 3, "no se sabe en qué tramo" | la misma, `prueba-funciones.txt` |
| `docker stats` fallido y contenedor detenido | Primera llamada a `docker stats` fallida; `simulador-modbus` detenido a los 18 s | una muestra ausente con hora y causa, el muestreo siguió; el simulador figura `running` y después `exited` con 0 B, 0 procesos y el dato crudo "0B / 0B" | `2026-11-19_050857-prueba-stats-fallido-detenido` |
| Observador de eventos interrumpido | Se detiene solo el `docker events` a los 10 s | "cobertura OOM incompleta", con la hora en que se notó | `2026-11-19_051010-prueba-observador-interrumpido` |
| Prueba negativa de la configuración | 64 MiB desplegados, verificador con 256 MiB esperados | una DIFERENCIA en la capacidad de `TELEMETRIA` | `2026-11-19_051104-configuracion-prueba-negativa` |
| Puertos de otro proyecto | `observar-streams.ps1` sobre `ensayo-a10-p4b` (contenedores creados, sin arrancar) mientras corre `ensayo-a10-p4` | se detuvo antes de escribir: "El puerto 8222 lo publica otro contenedor" | `2026-11-19_050655-revision-codex`, `prueba-puertos.txt` |
| Medición y hitos corregidos | Corte de 2 minutos con `medir-capacidad.ps1` y `hitos-corte.ps1` | primera lectura dentro del corte (15.508 B), rechazos con una lectura del contador a cada lado de la ventana y el mismo arranque, capacidad desplegada y candidata por separado, cinco hitos en orden. Solo comprueba los scripts: no sirve para dimensionar | `2026-11-19_051213-prueba-capacidad-corta` |
| Servicios faltantes | `configuracion-efectiva.ps1` sobre `ensayo-a10-p4b` con solo NATS e InfluxDB | "DIFERENCIA: falta" para los ocho servicios ausentes y los dos streams inexistentes | `2026-11-19_051532-prueba-servicios-faltantes` |
| Hitos sin stream | `hitos-corte.ps1` sobre `ensayo-a10-p4b` sin núcleo | objetivo, avance y alcance "sin observación (no existe el stream TELEMETRIA)"; ningún "objetivo alcanzado" | `2026-11-19_051546-prueba-hitos-sin-stream` |
| Hitos sin consumidor | Con el núcleo (crea el stream) y sin persistencia | "sin observación (no existe el consumidor persistencia)" | `2026-11-19_051617-prueba-hitos-sin-consumidor` |
| `docker compose start` fallido | `start` fallido a propósito | "El restablecimiento falló (código 1): este intento de recuperación no sirve", código de salida 1 y ningún hito posterior | `2026-11-19_051637-prueba-start-fallido` |
| Bloque de la verificación 24 | Par nuevo y par con puntos previos | pasa con el nuevo y falla con "Hay 2 puntos previos" | `2026-11-19_050655-revision-codex`, `prueba-v24.txt` |

(En la prueba de capacidad corta, las horas de las lecturas de rechazos salieron en UTC; después se pasaron a la hora local. Con el `docker.cmd` de prueba, el muestreo detiene el `cmd.exe` del observador y el `docker.exe` hijo sigue vivo: es un efecto del envoltorio, no del uso normal, donde el proceso es el propio `docker.exe`. El proyecto `ensayo-a10-p4b` se bajó con sus volúmenes conservados.)

# A11, paso 1. Herramientas de las pruebas funcionales

Scripts para armar, en cada corrida de A11, el conjunto esperado de identidades sin pasar por el middleware y compararlo con InfluxDB. Las corridas de A11 guardan su evidencia en `docs/validation/functional-tests/`, con la misma regla de una carpeta por corrida y ningún archivo sobrescrito.

## Qué se decidió

**Lo esperado no sale del núcleo:** el valor, la unidad y el nombre canónico esperados salen del mapeo del repositorio (`Leer-Mapeo`) aplicado a lo observado antes del núcleo, nunca del evento que produjo el núcleo.
- **Fuente MQTT:** lo que publicó la fuente, suscripto al broker con `mosquitto_sub` (`capturar-mqtt.ps1`). Es lo anterior al adaptador. Las lecturas se arman con las reglas del adaptador (`cmd/adaptador-mqtt/payload.go`): un campo numérico o booleano por lectura y ninguna si el timestamp no es RFC 3339 válido.
- **Fuente Modbus:** lo que entró al núcleo, capturado con tcpdump en la red del núcleo (`capturar-red.ps1 -Servicio nucleo`). En Modbus la identidad nace en el adaptador, que pone el timestamp al leer: no hay un conjunto anterior que observar. Lo que se pierde antes lo explican `consultas_fallidas` y `descartadas` del adaptador.

**Captura y decodificación fuera del middleware:** tcpdump captura y tshark decodifica, en contenedores aparte. El de tcpdump comparte la red del contenedor observado (`--network container:...`); los dos corren sin límite y fuera del presupuesto de A4, 4.7, y no cambian el camino del dato ni los contenedores del ensayo. La imagen (`scripts/captura/Dockerfile`, `a11-captura:tcpdump-4.99.6-r1-tshark-4.6.9-r0`) fija, sobre la misma base que los componentes propios, cuatro paquetes de Alpine 3.24: `tcpdump=4.99.6-r1` y `libpcap=1.10.7-r0` (main), `tshark=4.6.9-r0` y `wireshark-common=4.6.9-r0` (community). Cada captura registra el nombre y el ID de la imagen y las versiones de tcpdump y de tshark. Alpine retira las revisiones viejas: si el build falla porque la versión ya no está, se fija la nueva, se cambia el nombre de la imagen en `comun.ps1` y se registra.

**Por qué tshark (revisión de Codex):** el primer decodificador propio leía cada segmento TCP por separado. Una lectura cortada antes de `{"fuente":` desaparecía y la captura igual decía completa, y en Modbus las respuestas se unían a su pedido solo por número de transacción, así que dos conexiones con el mismo número se cruzaban. tshark rearma cada petición HTTP aunque llegue en varios segmentos y une cada respuesta Modbus con su pedido dentro de la misma conexión TCP (`modbus.request_frame`). Para Modbus hace falta indicarle el puerto con `-o mbtcp.tcp.port:5020`: con `-d` solo decodifica, sin distinguir pedido de respuesta.

**Una captura incompleta no da resultado:** cada captura termina con una línea `completa: si` o `completa: no (motivo)`. Es incompleta si:
- falta la estadística de tcpdump, o el kernel descartó paquetes;
- tshark marca un segmento previo no capturado, o hay datos que no forman una petición HTTP completa, que no son Modbus/TCP o que traen varias tramas en un segmento;
- un cuerpo no es exactamente una lectura, o una petición no es `POST /lecturas`;
- una respuesta Modbus es una excepción o no tiene pedido;
- no se capturó nada;
- `mosquitto_sub` no terminó por el tiempo pedido (código 27), o una línea no tiene la forma esperada.

`porcentaje-persistido.ps1` se niega a calcular con una captura que no diga `completa: si`.

**Captura lista:** ver el contenedor en `docker ps` o el proceso en `docker top` no prueba que la captura esté lista.
- `capturar-red.ps1` corre tcpdump en segundo plano, lee su salida y deja `captura-<servicio>-lista.txt` recién cuando tcpdump escribe "listening on".
- `capturar-mqtt.ps1` corre `mosquitto_sub` en segundo plano dentro de Mosquitto y publica un testigo por segundo en `planta/linea1/testigo-captura-a11`. Ese topic está cubierto por el filtro y el adaptador no lo escucha, porque se suscribe a una lista explícita. Deja `mqtt-broker-lista.txt` cuando ve el testigo capturado. Las líneas del testigo quedan en `mqtt-broker.txt` y `porcentaje-persistido.ps1` las aparta.

Un caso controlado espera esos archivos antes de publicar. En la corrida continua, perder el primer dato solo corre el comienzo de la ventana.

**`Leer-Mapeo` falla, no ignora:** PowerShell 5.1 no trae lector de YAML. Se lee línea por línea la forma de los archivos del repositorio:
- comentarios y líneas en blanco;
- `fuente: nombre`;
- `entradas:`;
- una entrada por línea, con los seis campos en el orden de A5, 5.4.

Cualquier otra línea corta el script con el archivo y el número de línea: tabulaciones, comillas simples, secuencias de escape, comentarios al final de una entrada, campos en otro orden, un número que no es decimal finito o un número con cero inicial (`010`, que YAML puede leer como octal). También cortan una fuente u origen repetido y un archivo sin fuente o sin entradas. No repite las validaciones del núcleo (factor distinto de cero, unicidad entre archivos, una unidad por variable): con un mapeo inválido el núcleo no arranca, y el script lee los mapeos con que arrancó.

**Porcentaje persistido:** 100 × identidades esperadas con un punto en InfluxDB con la misma unidad, el mismo timestamp y el valor a menos de 1e-9 relativo (el núcleo escala en float64) / identidades esperadas únicas y válidas.
- **Fuera del denominador:** solo lo que el núcleo rechazaría (fuente u origen sin mapeo, valor escalado no finito, timestamp fuera del rango de InfluxDB, `cmd/nucleo/transformar.go`). Va a `no-validas.csv`.
- **Varias veces con el mismo valor:** la identidad cuenta una sola vez.
- **INCONCLUSO, con el motivo, si:**
  - **hay conflictos:** la misma identidad con dos valores queda en el denominador con estado `conflicto`. No hay un valor correcto que esperar, porque InfluxDB conservaría uno solo;
  - **hay identidades anteriores al inicio de la corrida** (la hora en que se ordenó arrancar la primera captura): van al estado `anterior al inicio`, aunque tengan punto, porque un punto de otra corrida con la misma identidad contaría como persistido. No se aplica a los payloads que `publicar-mqtt.ps1` publicó en la misma carpeta, que comprobó sin puntos previos antes de publicar, como el ejemplo de A5, que tiene una fecha vieja a propósito;
  - **hay mensajes del broker que el script no pudo interpretar:** por ejemplo, claves que solo difieren en mayúsculas, que Go acepta y `ConvertFrom-Json` no. Se informan en `no-interpretados.csv` y nunca achican el conjunto en silencio;
  - **no se pudo cerrar la observación** (abajo).
- **Cruce MQTT:** con las dos capturas, se informan aparte las identidades MQTT vistas en el broker y no a la entrada del núcleo, o al revés. En los bordes de las ventanas de captura es esperable alguna.

**Cierre de la observación:** el objetivo de JetStream no cubre lo que todavía está en el buffer de un adaptador. Por eso, antes de consultar, `porcentaje-persistido.ps1` exige tres cosas, en orden, y anota cada paso en `cierre.csv`:
1. Los simuladores del proyecto están detenidos.
2. Cada adaptador del proyecto publicó, después de detenidos los simuladores, una muestra de contadores con `pendientes` en 0.
3. Recién entonces lee la última secuencia de `TELEMETRIA` y espera a que el piso de confirmación de `persistencia` la alcance.

Si algo de eso no se cumple en el tiempo pedido, el resultado es INCONCLUSO.

**Puntos previos en los casos controlados:** `publicar-mqtt.ps1` arma las identidades del payload con el mapeo y no publica si alguna ya tiene puntos en InfluxDB. El caso del payload repetido (una reentrega QoS 1) se publica con `-RepeticionDe <nombre>`: tiene que ser byte por byte igual a una publicación anterior de la misma carpeta, y queda registrado como repetición.

**Unidades en UTF-8:** `Q` usa `Invoke-RestMethod`, que en PowerShell 5.1 muestra °C como Â°C. `Consultar-Influx` decodifica la respuesta en UTF-8, para poder comparar unidades. `Q` queda como estaba.

**Límites:**
- La lectura del JSON del script no es la de Go. Coinciden en los payloads del simulador y de los casos controlados; si el script no puede leer un payload, el resultado es INCONCLUSO. Un JSON que `ConvertFrom-Json` acepta y Go rechaza no se detectaría.
- Los instantes del pcap salen del reloj de Docker Desktop, que se sincroniza con el de la estación.

| Script | Qué hace | Archivos |
|---|---|---|
| `comun.ps1` (A11) | `Leer-Mapeo`, `Rfc3339-A-Ns`, `Consultar-Influx`, `Preparar-Captura`, `Correr-Tshark`, `Lecturas-De-Pcap`, `Registros-Modbus-De-Pcap`, `Lecturas-De-Payload`, `Nuevo-Esperado`, `Agregar-Lectura`, `Consultar-Puntos`, `Comparar-Identidades`, `Puntos-Previos-De-Payload`, `Comprimir` | |
| `capturar-red.ps1` | tcpdump en la red del núcleo (lecturas que entran) o del simulador Modbus (pedidos y respuestas); tshark decodifica a CSV; el pcap queda comprimido | `captura-<servicio>-lista.txt`, `captura-<servicio>.pcap.gz`, `captura-<servicio>.txt`, `lecturas-nucleo.csv` o `registros-modbus.csv`, y si hay, `problemas-<servicio>.csv` |
| `capturar-mqtt.ps1` | `mosquitto_sub` dentro del contenedor de Mosquitto, con la hora de llegada en nanosegundos y el testigo | `mqtt-broker-lista.txt`, `mqtt-broker.txt`, `mqtt-broker-info.txt`, y si hay, `mqtt-broker-otras.txt` |
| `publicar-mqtt.ps1` | Comprueba que no haya puntos previos y publica un payload conocido con QoS 1 desde un archivo de la corrida | `payload-<nombre>.json`, `publicaciones.csv` (con SHA-256) |
| `contadores.ps1` | Última muestra de contadores de cada componente, al principio o al final | `contadores-inicio.csv` o `contadores-fin.csv` |
| `porcentaje-persistido.ps1` | Conjunto esperado, cierre, consulta y comparación | `esperadas.csv`, `persistido.csv`, `cierre.csv`, `porcentaje.txt`, y si hay, `faltantes.csv`, `no-validas.csv`, `no-interpretados.csv`, `cruce-mqtt.csv` |
| `probar-herramientas-a11.ps1` | Las pruebas de esta sección | `resultados.txt` y una subcarpeta por caso |

## Cómo se cierra una corrida de A11 (paso 4)

Al terminar la ventana de observación:
1. Dejar que terminen las capturas (`capturar-red.ps1` y `capturar-mqtt.ps1`).
2. Detener los dos simuladores. Desde ahí no entra telemetría nueva:

```powershell
docker compose -p ensayo-a11 stop simulador-modbus simulador-mqtt
```

3. Correr `porcentaje-persistido.ps1`. Espera la muestra de cada adaptador con `pendientes` en 0, fija la secuencia objetivo y espera la confirmación. Cada componente publica cada 10 s, así que el cierre tarda al menos eso.

```powershell
.\scripts\porcentaje-persistido.ps1 -Carpeta $c -Proyecto ensayo-a11
```

4. Volver a levantar los simuladores solo después.

## Cómo se verifica

Pruebas de las herramientas, sin el middleware ni un proyecto de ensayo, con el entorno principal bajado (la parte con contenedores usa 8086 y 8222). Corridas el 26/11/2026 en Windows PowerShell 5.1:

```powershell
$c = .\scripts\nueva-corrida.ps1 -Base docs\validation\functional-tests -Escenario prueba-herramientas
.\scripts\probar-herramientas-a11.ps1 -Carpeta $c
```

- **Sin contenedores:**
  - `Leer-Mapeo` con los mapeos desplegados (30 entradas por fuente, `0.10471975511965978` exacto, °C en bytes `C2-B0-43`). Cortan todos con su motivo: 20 archivos con una sola cosa mal (entre ellos un factor `010` y un desplazamiento `-01.5`), la misma fuente en dos archivos y una carpeta sin mapeos. `0` y `0.5` se admiten.
  - `Rfc3339-A-Ns` contra 19 referencias calculadas con Go, con la misma forma y la misma conversión que el adaptador (`rfc3339-go.go.txt` y `rfc3339-go.txt`). Incluyen el ejemplo de A5, 1 ns, zonas de ±23:59, los extremos de int64 (con el nanosegundo siguiente a cada uno, que se rechaza), siete formas inválidas y un salto de línea al final, que Go rechaza y que con `$` .NET habría aceptado.
  - `Lecturas-De-Payload` con el payload del simulador, el ejemplo de A5, timestamps inválidos o con salto de línea, campos que no son números, y tres payloads que el script no puede interpretar: claves que solo difieren en mayúsculas, JSON ilegible y un número cuyo texto no se puede leer.
  - El conjunto esperado y la comparación con puntos inventados: cada estado, repetidas, el conflicto dentro del denominador, los cinco motivos de no válida, el extremo de rango admitido y la regla del inicio con la excepción de la publicación comprobada.
- **Con pcaps sintéticos decodificados por tshark:**
  - dos conexiones Modbus con el mismo número de transacción y las respuestas en orden invertido: cada registro queda con la dirección de su pedido;
  - una conexión HTTP tomada por la mitad y un segmento perdido en medio de una petición: los dos van a problemas, y la petición completa de otra conexión se lee bien.
- **Con contenedores descartables** (proyecto `prueba-a11-herramientas`, borrado al terminar; cada captura se espera por su archivo de lista, sin esperas fijas):
  - `capturar-red` contra un servidor HTTP de juguete hecho con `nc`: cuatro lecturas exactas, con la captura completa. El corte de Codex, con el primer segmento terminado en `{"fu`, se rearma en una lectura y la captura queda completa.
  - `capturar-red` contra un servidor Modbus de juguete: cuatro registros unidos a su pedido, y una excepción informada como problema.
  - `capturar-mqtt` y `publicar-mqtt` contra un Mosquitto con la imagen del entorno:
    - lista por el testigo;
    - tres payloads recibidos byte por byte, uno de ellos como repetición declarada, y los testigos apartados;
    - no publica con un punto previo ni una repetición distinta, y no sobrescribe.
  - `porcentaje-persistido` contra un NATS y un InfluxDB vacíos, con puntos escritos a mano, un "simulador" detenido y un "adaptador" quieto con su muestra de contadores:
    - modbus-01 3 de 6 (50 %), mqtt-01 4 de 4 (con el ejemplo de A5 como publicación comprobada) y total 7 de 10 (70 %);
    - °C leído bien, el testigo apartado y tres identidades solo en el broker;
    - INCONCLUSO por un conflicto, por un timestamp anterior al inicio, por el ejemplo de A5 sin publicación comprobada, por un payload no interpretable, por un simulador corriendo, por pendientes en el adaptador y por un mensaje sin confirmar;
    - corta con una captura incompleta.
  - `contadores` con una muestra escrita a mano.

Resultado: 75 casos, 0 fallas, en la carpeta `2026-11-26_205633-prueba-herramientas-codex`. La carpeta `2026-11-26_151209-prueba-herramientas` es la de la primera versión, antes de la revisión de Codex (57 casos, con el decodificador propio). Los archivos de entrada de los casos son datos de prueba, no resultados de un ensayo: scripts de `nc`, pcaps sintéticos, `puntos-influx.txt` y las capturas inventadas de las subcarpetas `porcentaje*`, marcadas "datos inventados para la prueba".

**Rendimiento:** medido con la primera versión, con un pcap armado replicando registros hasta 36.000 lecturas (el tamaño de una corrida de 10 minutos). El conjunto esperado tardó 9,4 s y la comparación 14,6 s. La decodificación con tshark no se midió a esa escala: se mide en la corrida del paso 4.

**Fallas encontradas al probar, corregidas antes de la corrida final:**
- Primera versión: los clientes de prueba mandaban antes de que tcpdump estuviera escuchando (0 paquetes capturados, y en Modbus faltaron los pedidos). Lo resolvió el archivo de lista.
- Primera versión: en PowerShell 5.1, `$PSScriptRoot` está vacío en los valores por defecto de `param`.
- Revisión de Codex: `Select-Object -First 1` sobre la salida de `tshark --version` cortaba la tubería y terminaba el proceso con código -1.
- Revisión de Codex: la prueba de `contadores` escribía su muestra más de un minuto antes de consultar, y el script solo mira el último minuto.

Las corridas con fallas fueron en el scratchpad. Una corrida de la primera versión quedó, por un error de escape de Git Bash, en una carpeta mal ubicada en la raíz del repositorio (`docsvalidationfunctional-tests`) y se borró sin usarla.
