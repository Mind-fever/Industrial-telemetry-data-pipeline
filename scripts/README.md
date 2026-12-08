# Scripts de medición (`scripts/`)

## Estado actual

**Qué es:** los scripts de Windows PowerShell 5.1 que registran cada corrida de A10 a A13 y calculan sus resultados, más la imagen de captura de red y un script de Node.js para las figuras de Grafana. `nueva-corrida.ps1` crea la carpeta de cada corrida (`AAAA-MM-DD_HHMMSS-escenario`, con `-Base` y `-Escenario`), y los scripts de la corrida reciben esa carpeta con `-Carpeta`. La protección contra sobrescritura cubre los archivos de evidencia que el registro declara protegidos: `capturar-grafana.mjs`, por ejemplo, escribe su imagen con `writeFileSync` y puede reemplazar un archivo existente. Los scripts que miran contenedores reciben `-Proyecto`, y cada uno comprueba los puertos que usa: por ejemplo, `configuracion-efectiva.ps1` comprueba que 8222 lo publique el NATS del proyecto, y `contadores.ps1`, que 8086 lo publique su InfluxDB. Sin observación, el resultado es "sin observación" o "inconcluso", nunca un cero.

| Archivo | Qué hace | Sección del registro |
|---|---|---|
| `comun.ps1` | Funciones compartidas: consultas a InfluxDB y a `/jsz`, puertos, comandos nativos con plazo y código de salida, mapeos, captura y decodificación, comparación de identidades, cierre | A10, A11 y A12 |
| `nueva-corrida.ps1` | Crea la carpeta de la corrida | A10 |
| `configuracion-efectiva.ps1` | Guarda la configuración efectiva, la compara con lo decidido y registra el tablero | A10 |
| `muestrear-recursos.ps1` | `docker stats` periódico, estado de cada contenedor y eventos `oom` | A10 y A13 |
| `observar-streams.ps1` | Streams y consumidores desde `/jsz` | A10 |
| `medir-capacidad.ps1` | Corte de InfluxDB y regla de capacidad de los streams | A10 |
| `hitos-corte.ps1` | Restablece InfluxDB y registra los hitos de la recuperación | A10 y A12 |
| `capturar-red.ps1` | tcpdump en la red del núcleo o de Modbus; tshark decodifica | A11 y A12 |
| `capturar-mqtt.ps1` | `mosquitto_sub` en el broker, con testigo | A11 |
| `publicar-mqtt.ps1` | Publica un payload conocido con QoS 1, sin puntos previos, salvo repetición verificada con `-RepeticionDe` | A11 |
| `contadores.ps1` | Última muestra de contadores, al inicio o al final | A11 |
| `porcentaje-persistido.ps1` | Conjunto esperado, cierre y comparación con InfluxDB | A11 y A12 |
| `captura/Dockerfile` | Imagen con tcpdump y tshark en versiones fijas | A11 |
| `cortar-base.ps1` | Corta InfluxDB (`detener` o `pausar`) | A12 |
| `decodificar-captura.ps1` | Decodifica después una captura pendiente | A12 |
| `guardar-cierre.ps1` | Guarda el cierre con el ensayo levantado | A12 |
| `capturar-metricas.ps1` | Captura `metricas.>` en el bus | A12 |
| `corrida-corte.ps1` | Orquesta una corrida de corte | A12 |
| `analizar-corte.ps1` | Sobrantes, tramos, vaciado, balances y primer fallo | A12 |
| `metricas-del-corte.ps1` | Bus contra InfluxDB, huecos y ocupación de los streams | A12 |
| `registrar-tablero.ps1` | Apertura y cierre del tablero | A12 |
| `corrida-regimen.ps1` | Orquesta una corrida de régimen con su ventana | A13 |
| `cgroup-recursos.ps1` | Contadores del cgroup, leídos desde afuera | A13 |
| `datos-estacion.ps1` | Equipo y Docker | A13 |
| `extraer-regimen.ps1` | Contadores, latencia y conteo de telemetría de InfluxDB | A13 |
| `analizar-regimen.ps1` | Tasas, latencia y recursos, solo con archivos | A13 |
| `probar-herramientas-a11.ps1`, `-a12`, `-a13` | Las pruebas de cada actividad | A11, A12 y A13 |
| `capturar-grafana.mjs` | Captura un tablero de Grafana local con Chrome sin ventana, solo lectura | Sin sección: su uso está en el encabezado del archivo |

**Cómo se ejecuta:** desde la raíz, con el proyecto de ensayo levantado (`docker compose -p <proyecto> up -d --build --wait`):

```powershell
$c = .\scripts\nueva-corrida.ps1 -Base docs\validation\<actividad> -Escenario <escenario>
.\scripts\configuracion-efectiva.ps1 -Carpeta $c -Proyecto <proyecto> -Tablero cerrado
```

Los orquestadores (`corrida-corte.ps1`, `corrida-regimen.ps1`) lanzan los demás. Los procedimientos de cada ensayo están en los README de `docs/validation/`.

**Cómo se verifica:** cada sección del registro tiene su «Cómo se verifica»: las verificaciones 20 a 24 y las pruebas de la revisión externa (A10); `probar-herramientas-a11.ps1` (A11, y como regresión en A12); `probar-herramientas-a12.ps1`, la prueba de escala y la prueba del orquestador (A12); `probar-herramientas-a13.ps1` y la prueba corta (A13). Las ejecuciones completas de los orquestadores son el escenario 1 de A12, con un corte de una hora (`docs/validation/resilience-tests/2026-12-01_192611-escenario1-stop-60min`), y la serie de A13, con una ventana nominal de una hora por corrida (las tres carpetas `*-regimen-60min-corrida-*` de `docs/validation/metrics-analysis/`).

**Límites conocidos:** cada sección los declara. Entre ellos: la lectura de JSON del script no es la de Go; los instantes del pcap y de los logs salen del reloj de Docker Desktop; la protección contra sobrescritura no cubre dos scripts lanzados a la vez sobre el mismo archivo; y el restablecimiento de emergencia no cubre que se mate el orquestador desde afuera.

## Registro de construcción y verificación

Lo que sigue es el registro de cada script, en el orden en que se construyeron, con sus pruebas y los resultados de cada corrida.

### A10, paso 4. Scripts de medición y capacidades de los streams

Scripts de PowerShell (Windows PowerShell 5.1) para registrar cada corrida y dimensionar los dos streams. Los usan las verificaciones de A10 y las corridas de la Fase IV: A11 (`docs/validation/functional-tests/`), A12 (`resilience-tests/`) y A13 (`metrics-analysis/`). Las verificaciones de este paso no son ensayos formales: comprueban las herramientas y el dimensionamiento, y su evidencia queda en `docs/validation/a10-herramientas/`.

#### Qué se decidió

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

#### Cómo se verifica

Verificaciones de herramientas y dimensionamiento de A10, en el proyecto de ensayo `ensayo-a10-p4`, con volúmenes propios y el entorno principal bajado. Comandos corridos en Windows PowerShell 5.1, desde la raíz del repositorio. Corridas del 19/11/2026, horas de la estación (-03:00). Las verificaciones 20 a 24 se corrieron con la primera versión de los scripts; las correcciones de la revisión externa se probaron después con pruebas cortas (al final), sin repetir el corte largo. Los CSV y logs de cada corrida quedan como salieron.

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

#### Pruebas de la revisión externa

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

### A11, paso 1. Herramientas de las pruebas funcionales

Scripts para armar, en cada corrida de A11, el conjunto esperado de identidades sin pasar por el middleware y compararlo con InfluxDB. Las corridas de A11 guardan su evidencia en `docs/validation/functional-tests/`, con la misma regla de una carpeta por corrida y ningún archivo sobrescrito.

#### Qué se decidió

**Lo esperado no sale del núcleo:** el valor, la unidad y el nombre canónico esperados salen del mapeo del repositorio (`Leer-Mapeo`) aplicado a lo observado antes del núcleo, nunca del evento que produjo el núcleo.
- **Fuente MQTT:** lo que publicó la fuente, suscripto al broker con `mosquitto_sub` (`capturar-mqtt.ps1`). Es lo anterior al adaptador. Las lecturas se arman con las reglas del adaptador (`cmd/adaptador-mqtt/payload.go`): un campo numérico o booleano por lectura y ninguna si el timestamp no es RFC 3339 válido.
- **Fuente Modbus:** lo que entró al núcleo, capturado con tcpdump en la red del núcleo (`capturar-red.ps1 -Servicio nucleo`). En Modbus la identidad nace en el adaptador, que pone el timestamp al leer: no hay un conjunto anterior que observar. Lo que se pierde antes lo explican `consultas_fallidas` y `descartadas` del adaptador.

**Captura y decodificación fuera del middleware:** tcpdump captura y tshark decodifica, en contenedores aparte. El de tcpdump comparte la red del contenedor observado (`--network container:...`); los dos corren sin límite y fuera del presupuesto de A4, 4.7, y no cambian el camino del dato ni los contenedores del ensayo. La imagen (`scripts/captura/Dockerfile`, `a11-captura:tcpdump-4.99.6-r1-tshark-4.6.9-r0`) fija, sobre la misma base que los componentes propios, cuatro paquetes de Alpine 3.24: `tcpdump=4.99.6-r1` y `libpcap=1.10.7-r0` (main), `tshark=4.6.9-r0` y `wireshark-common=4.6.9-r0` (community). Cada captura registra el nombre y el ID de la imagen y las versiones de tcpdump y de tshark. Alpine retira las revisiones viejas: si el build falla porque la versión ya no está, se fija la nueva, se cambia el nombre de la imagen en `comun.ps1` y se registra.

**Por qué tshark (revisión externa):** el primer decodificador propio leía cada segmento TCP por separado. Una lectura cortada antes de `{"fuente":` desaparecía y la captura igual decía completa, y en Modbus las respuestas se unían a su pedido solo por número de transacción, así que dos conexiones con el mismo número se cruzaban. tshark rearma cada petición HTTP aunque llegue en varios segmentos y une cada respuesta Modbus con su pedido dentro de la misma conexión TCP (`modbus.request_frame`). Para Modbus hace falta indicarle el puerto con `-o mbtcp.tcp.port:5020`: con `-d` solo decodifica, sin distinguir pedido de respuesta.

**Una captura incompleta no da resultado:** cada captura termina con una línea `completa: si` o `completa: no (motivo)`. Es incompleta si:
- falta la estadística de tcpdump, o el kernel descartó paquetes;
- tshark marca un segmento previo no capturado, o hay datos que no forman una petición HTTP completa, que no son Modbus/TCP o que traen varias tramas en un segmento;
- un cuerpo no es exactamente una lectura, o una petición no es `POST /lecturas`;
- una respuesta Modbus es una excepción o no tiene pedido;
- no se capturó nada;
- `mosquitto_sub` no terminó por el tiempo pedido (código 27), o una línea no tiene la forma esperada.

`porcentaje-persistido.ps1` se niega a calcular con una captura que no diga `completa: si`.

**Copias TCP de un pedido Modbus (A12, escenario 3):** si el simulador se detiene con un pedido en curso, el kernel del adaptador lo retransmite, y tshark no decodifica esas copias como Modbus. Se cuentan aparte (`copias-tcp-<servicio>.csv` y la línea "copias TCP de pedidos ya capturados (aparte)"), no como problema, solo si son verificables: misma conexión, mismos puertos de origen y destino, mismo número de secuencia y mismo contenido que un pedido Modbus capturado completo en una trama anterior. Un pedido cuenta como original solo si su segmento es una única unidad Modbus/TCP completa (cabecera MBAP con protocolo 0 y exactamente los bytes que indica su longitud); un pedido rearmado de varios segmentos no lo es. La hora no alcanza para excluir una trama. Un segmento faltante, datos con otro contenido o en otra secuencia, y la copia de un fragmento que tshark atribuye a un pedido ya rearmado en una trama anterior siguen siendo problemas (revisión externa, 02/12/2026). `Decodificar-Pcap` comprueba las rutas de `registros-modbus.csv`, `problemas-<servicio>.csv` y `copias-tcp-<servicio>.csv` antes de escribir cualquiera: si una existe, se detiene sin salida parcial. Pasó en la prueba corta de la saturación (`2026-12-01_235734-prueba-saturacion-1mib-buffer600-120s`): 15 copias de la transacción 554, mandada con el simulador ya detenido. Los reprocesamientos con esta regla están en `2026-12-02_003738-reproceso-prueba-saturacion-copias-tcp` y, después de la revisión externa, en `2026-12-02_024803-reproceso-prueba-saturacion-copias-tcp`.

**El mismo caso en la captura del núcleo (comprobado el 02/12/2026, sin cambiar código):** `Lecturas-De-Pcap` también saltea una trama con `tcp.reassembled_in`, aunque apunte a una trama anterior. Se contaron, con la misma configuración de tshark (`-2 -n -d tcp.port==8080,http`, `Correr-Tshark`), las tramas que cumplen a la vez `tcp.len > 0`, sin `http.request` y con `tcp.reassembled_in` anterior a la trama actual, en las capturas del núcleo que sustentan resultados. Todas dieron 0. La columna "Tramas" cuenta las tramas con datos que devolvió tshark. En las nueve, cada una es una petición HTTP completa y su número coincide con el de lecturas decodificadas (`lecturas-nucleo.csv`): ninguna petición llegó fragmentada.

| Actividad | Corrida | Tramas | Tramas sin petición con `tcp.reassembled_in` anterior |
|---|---|---|---|
| A11 | `2026-11-27_045859-escenario1-solo-modbus/traza-modbus` | 581 | 0 |
| A11 | `2026-11-27_123347-escenario2-dos-fuentes/traza-mqtt` | 2.373 | 0 |
| A11 | `2026-11-27_130339-persistido-10min` | 36.000 | 0 |
| A11 | `2026-11-27_131606-casos-mqtt` | 4 | 0 |
| A12 | `2026-12-01_192611-escenario1-stop-60min` | 241.680 | 0 |
| A12 | `2026-12-01_215826-escenario2-pausa-10min-corrida-1` | 61.590 | 0 |
| A12 | `2026-12-01_222448-escenario2-pausa-10min-corrida-2` | 61.560 | 0 |
| A12 | `2026-12-01_225100-escenario2-pausa-10min-corrida-3` | 61.530 | 0 |
| A12 | `2026-12-02_025511-escenario3-saturacion-4mib-buffer3600-600s` | 49.328 | 0 |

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

#### Cómo se cierra una corrida de A11 (paso 4)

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

#### Cómo se verifica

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
  - `capturar-red` contra un servidor HTTP de juguete hecho con `nc`: cuatro lecturas exactas, con la captura completa. El corte de la revisión externa, con el primer segmento terminado en `{"fu`, se rearma en una lectura y la captura queda completa.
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

Resultado: 75 casos, 0 fallas, en la carpeta `2026-11-26_205633-prueba-herramientas-codex`. La carpeta `2026-11-26_151209-prueba-herramientas` es la de la primera versión, antes de la revisión externa (57 casos, con el decodificador propio). Los archivos de entrada de los casos son datos de prueba, no resultados de un ensayo: scripts de `nc`, pcaps sintéticos, `puntos-influx.txt` y las capturas inventadas de las subcarpetas `porcentaje*`, marcadas "datos inventados para la prueba".

**Rendimiento:** medido con la primera versión, con un pcap armado replicando registros hasta 36.000 lecturas (el tamaño de una corrida de 10 minutos). El conjunto esperado tardó 9,4 s y la comparación 14,6 s. La decodificación con tshark no se midió a esa escala: se mide en la corrida del paso 4.

**Fallas encontradas al probar, corregidas antes de la corrida final:**
- Primera versión: los clientes de prueba mandaban antes de que tcpdump estuviera escuchando (0 paquetes capturados, y en Modbus faltaron los pedidos). Lo resolvió el archivo de lista.
- Primera versión: en PowerShell 5.1, `$PSScriptRoot` está vacío en los valores por defecto de `param`.
- Revisión externa: `Select-Object -First 1` sobre la salida de `tshark --version` cortaba la tubería y terminaba el proceso con código -1.
- Revisión externa: la prueba de `contadores` escribía su muestra más de un minuto antes de consultar, y el script solo mira el último minuto.

Las corridas con fallas fueron en el scratchpad. Una corrida de la primera versión quedó, por un error de escape de Git Bash, en una carpeta mal ubicada en la raíz del repositorio (`docsvalidationfunctional-tests`) y se borró sin usarla.

### A12, paso 1. Herramientas de los ensayos de resiliencia

Scripts para correr, en cada ensayo de A12, un corte de InfluxDB con las dos fuentes activas y comprobar después qué se persistió, cuándo se recuperó cada parte y qué pasó con las métricas. Los ensayos se limitan a "fallas lógicas y cortes temporales del servicio de base de datos" (anteproyecto, VIII.A). La evidencia va a `docs/validation/resilience-tests/`, con la misma regla de una carpeta por corrida y ningún archivo sobrescrito.

#### Qué se decidió

**Dos formas de cortar (`cortar-base.ps1`):**
- `-Modo detener`: `docker compose stop influxdb`. Es el corte temporal del servicio.
- `-Modo pausar`: `docker compose pause influxdb`. InfluxDB sigue desplegado, pero su proceso queda suspendido. Es una interpretación experimental propia de "fallas lógicas" (aprobada el 30/11/2026). Lo que haga el middleware ante eso (un timeout, una reentrega, una escritura que se completa al reanudar) es un resultado que el ensayo tiene que distinguir: el script no supone nada.

El script registra la orden, el retorno del comando y el estado observado del contenedor (`corte.csv`, con la hora de la estación y en nanosegundos). Si el comando falla o el contenedor no queda detenido o en pausa, termina con código 1 y ese intento no sirve. `hitos-corte.ps1` restablece con el mismo `-Modo` (`start` o `unpause`).

**Conjunto cerrado (`corrida-corte.ps1`):** la corrida arranca y termina con las fuentes quietas. Así todo lo que entra en la ventana está capturado, y todo punto de la ventana tiene que ser una identidad esperada.
1. Configuración efectiva, con 0 diferencias exigidas.
2. Se detienen `simulador-modbus` y `simulador-mqtt` y se espera el drenaje: una muestra de cada adaptador con `pendientes` en 0 y el piso de confirmación en la última secuencia de `TELEMETRIA`.
3. Se lanzan las capturas y los observadores y se espera el archivo de lista de cada uno: núcleo, broker, bus de métricas, `/jsz`, recursos y OOM y, en la saturación, la red del adaptador Modbus. Con todo listo empieza la ventana de la corrida.
4. Contadores base (`contadores.ps1 -Momento inicio`), y recién ahí se arrancan los simuladores.
5. Operación normal, corte, tiempo de corte y restablecimiento con sus hitos.
6. Tiempo posterior, contado desde la orden de restablecimiento, y se detienen los simuladores. Las capturas siguen hasta el drenaje, con plazo máximo.
7. Fin de las capturas y comprobación de las capturas obligatorias (los informes de núcleo, broker y bus de métricas, y en la saturación el de Modbus, con sus datos). Logs de la ventana de cinco servicios, contadores de fin, cierre guardado (`guardar-cierre.ps1`, siempre, con el ensayo levantado), `porcentaje-persistido.ps1 -CierreGuardado cierre-guardado.csv -FuentesEsperadas modbus-01,mqtt-01`, `analizar-corte.ps1` y `metricas-del-corte.ps1`. Si falta una captura obligatoria o sus datos (por ejemplo, porque falló su `docker cp`), el porcentaje y el análisis no se calculan y la corrida queda INCONCLUSO, con código 2.

Cada espera tiene plazo máximo. Los procesos en paralelo se lanzan con `Start-Process -PassThru` y se detienen por su PID. Ninguna función del orquestador escribe en la salida más que lo que devuelve: en A11, `Lanzar` devolvía también la línea de la bitácora, y eso cortó la corrida. Si algo falla, el orquestador detiene lo lanzado, restablece InfluxDB si quedó cortada, lo registra como "restablecimiento de emergencia" y termina con código 1. Al final comprueba que el drenaje se observó antes de que terminara cada captura.

**Plazos y restablecimiento de emergencia (revisión externa del paso 1):** todas las llamadas HTTP llevan `-TimeoutSec` (10 s para `/jsz`, 120 s para InfluxDB, en `comun.ps1`). Cada `docker compose` del orquestador, de `cortar-base.ps1` y de `hitos-corte.ps1` corre con `Nativo-Con-Plazo` (120 s por defecto, `-PlazoComposeSegundos`), y cada script hijo del orquestador con `Script-Con-Plazo`: si no termina, se lo detiene por su PID. En el `finally`, si la base se cortó, el orquestador mira el contenedor y, si sigue detenido o en pausa, lo restablece (`Restablecer-Si-Cortada`) y lo registra. Corre también si `hitos-corte.ps1` se colgó antes de restablecer, o si el orquestador se corta con Ctrl+C: InfluxDB no queda cortada indefinidamente. No cubre que se mate el proceso del orquestador desde afuera. En ese caso, además, el `docker events` que lanza `muestrear-recursos.ps1` sigue corriendo y retiene `eventos-oom.jsonl` y `eventos-oom.err`. Hay que buscarlo y detenerlo por su PID.

**Tiempos, todos desde la orden de restablecimiento (`hitos-corte.ps1`):** cada hito lleva `desde_orden_ms` en `hitos.csv`.

| Hito | Evidencia |
|---|---|
| Orden de restablecimiento y retorno del comando | Reloj de la estación |
| Arrancó el contenedor de InfluxDB (solo `detener`) | `State.StartedAt` de `docker inspect`, reloj de Docker. Con `unpause` el proceso sigue con el mismo arranque, y el script lo comprueba |
| La base volvió a responder | Primer 204 de `/ping` |
| Telemetría volvió a escribirse | Primer 204 de telemetría posterior al fallo, en el log de la persistencia |
| El consumidor alcanzó la secuencia objetivo | Cada lectura de `/jsz` se fecha con el inicio y el fin de su petición (`sondeo.csv`). El cruce cae entre el inicio de la última lectura por debajo del objetivo y el fin de la primera que lo alcanza, cada uno con sus ms desde la orden. Si el piso ya estaba en el objetivo antes de la orden, no hay cruce que atribuir a la recuperación y el hito no se emite |

No se informa ningún tiempo entre `/ping` y la primera escritura: el 204 de telemetría puede verse antes que el de `/ping` (en la prueba de la pausa, `2026-11-30_063405-prueba-herramientas`, la persistencia de juguete lo mostró a los 279 ms y `/ping` respondió a los 840 ms). El primer avance del piso de confirmación se registra, pero no define ningún tiempo. El vaciado de los adaptadores sigue la misma regla en Modbus y en MQTT (`analizar-corte.ps1`, ajuste de Santiago del 30/11/2026). Las dos últimas muestras de contadores tomadas durante el corte, antes de la orden de restablecimiento, tienen que tener `pendientes` mayor que 0, el mismo `arranque` y una separación de hasta 15 s (la regla de huecos de A12). Si se cumple, el vaciado es la primera muestra posterior a la orden con `pendientes` en 0, con el mismo `arranque` y sin huecos de más de 15 s desde la última muestra anterior, y se informan los ms desde la orden hasta esa muestra (resolución de 10 s). Con una sola muestra positiva, con observaciones faltantes o con un reinicio antes de observar el 0, el tiempo queda vacío y se dice el motivo. Una sola muestra positiva puede ser una consulta en curso cuando se tomó la muestra. **Corrida histórica `2026-11-30_221846-prueba-orquestador-detener-codex`:** con la regla anterior, de una sola muestra, informó "vació" a los 2.554 ms para Modbus. La última muestra antes de la orden tenía 30 pendientes, las 30 lecturas de una consulta, y la anterior, 0. Con la regla nueva, ese caso es "sin tiempo: una sola muestra positiva": el 2.554 ms no es un tiempo de vaciado. La carpeta no se rehízo; su `analisis-corte.txt` conserva lo que dio la regla de entonces.

**Duración del corte:** se informan las dos, la pedida (`-SegundosCorte`) y la efectiva, de la orden del corte a la orden de restablecimiento, en `corrida-corte.txt` y en `analisis-corte.txt`. La efectiva es mayor por lo que tardan los comandos y los scripts entre las dos órdenes: en la prueba de 60 s fue de 68,5 s.

**Qué se persistió (`analizar-corte.ps1`):** el porcentaje lo calcula `porcentaje-persistido.ps1`, igual que en A11, y lo establece solo esa comparación final, no el piso de confirmación. `analizar-corte.ps1` agrega:
- **Ventana:** desde el "Inicio de la ventana" de `linea-de-tiempo.csv` hasta la hora del cierre guardado (`cierre-guardado.txt`). La fija la corrida, no el momento en que se corre el análisis: un punto escrito después, por ejemplo al repetir el análisis más tarde, no entra.
- **Consulta completa:** toda la medición `telemetria` en la ventana de la corrida, sin filtrar por fuente ni activo, en tramos de 5 minutos. Las respuestas quedan comprimidas en `influx-telemetria/`, con su índice.
- **Comprobación cruzada:** con esa consulta se recalcula el estado de cada identidad y se compara con `persistido.csv`. Una diferencia deja el análisis INCONCLUSO.
- **Puntos sobrantes:** puntos de la ventana que no son ninguna identidad esperada (por ejemplo, otro activo, o un timestamp que cambió en una reentrega). Con el conjunto cerrado, se esperan cero.
- **Un punto por identidad:** una identidad con puntos en más de una serie (otra unidad) se informa. Para la recomendación 1 de Román, `reentregas` mayor que 0 en la persistencia, cero sobrantes y un punto correcto por identidad sostienen un resultado del conjunto. No se afirma, por la duración de un `/write` en el log de InfluxDB, que hubo dos escrituras superpuestas del mismo evento.
- **Escritura tardía en la pausa** (decisión de Santiago, 30/11/2026): una escritura que InfluxDB completa al reanudarse, después del timeout del cliente, queda indeterminada con esta instrumentación, porque no se activa el log HTTP de InfluxDB. En una pausa, `analizar-corte.ps1` lo dice así y deja lo que sí se acredita: el timeout (el primer fallo de escritura, con su texto), el aumento de `reentregas` de la persistencia, el primer 204 posterior (de `hitos.csv`) y cuántas identidades correctas tienen un solo punto, cuántas más de uno y los sobrantes.
- **Tramos:** por el timestamp de la medición. Cuenta las tomadas antes del corte, durante y después del restablecimiento, y qué proporción apareció correctamente al cierre. El tramo no dice cuándo se escribió la medición: una lectura tomada antes del corte puede haber quedado pendiente y escribirse al volver la base.
- **Saturación, MQTT:** las faltantes se cuentan y se comparan con el incremento de `descartadas`. El contador no lleva identidades, así que no se atribuye cada faltante a un descarte.
- **Saturación, Modbus:** el factor 30 se aplica a las respuestas completas y exitosas del conjunto observado en la red del adaptador (40 registros, el bloque de `config/adaptadores/modbus-01.yaml`). Ese número se compara con las identidades correctas más los incrementos de `descartadas` y `rechazadas`.
- **Primer fallo de escritura** después de la orden del corte, con el texto que escribió la persistencia. No se clasifica: el texto queda a la vista.

**Captura Modbus desde el adaptador:** `capturar-red.ps1 -Servicio adaptador-modbus` captura en la red del adaptador. Capturar en la del simulador no sirve en A12: el simulador se detiene durante la corrida, y el contenedor de captura comparte su red.

**Métricas durante el corte (punto 4 de Román al aprobar A4):**
- `capturar-metricas.ps1` se suscribe a `metricas.>` con nats-box (la imagen del perfil `verificacion`), en un contenedor aparte en la red del de NATS. Es una suscripción simple: no consume del stream `METRICAS` y recibe cada publicación, aunque el stream la rechace. Queda lista al recibir la primera muestra. La captura está completa si `nats sub` terminó por el tiempo pedido (código 130), no escribió nada en su salida de errores y cada línea es una muestra.
- `metricas-del-corte.ps1` compara cada muestra del bus con InfluxDB por medición, etiquetas y timestamp, campo por campo. Informa lo que está solo en el bus, lo que está solo en InfluxDB (entre la lista más 1 s y el fin de la captura menos 5 s) y los campos distintos.
- **Cierre de `METRICAS`:** antes de consultar InfluxDB, `metricas-del-corte.ps1` lee la última secuencia de `METRICAS` (después de terminada la captura) y espera hasta 60 s a que el piso de confirmación de `persistencia-metricas` la alcance. Si no la alcanza, lo que está solo en el bus queda "pendiente", no "ausente en InfluxDB", y el resultado queda INCONCLUSO.
- **Muestras esperadas:** cada componente publica sus contadores cada 10 s, más una al arrancar y otra en un cierre ordenado, que en un ensayo no hay. Salen de la ventana de la comparación (de la lista más 1 s al fin menos 5 s) para cada serie esperada: los dos adaptadores, el núcleo y la persistencia por stream, estén o no en InfluxDB. Dentro del mismo arranque, dos muestras separadas por más de 15 s marcan un hueco, con redondeo(separación / 10 s) − 1 ausentes en los instantes anterior + 10 s, + 20 s… Los bordes de la ventana cuentan como una muestra: una serie que deja de publicar a mitad del ensayo tiene ausentes hasta el final, y una serie sin muestras, redondeo(ventana / 10 s). Al corte se le atribuyen solo los instantes esperados que caen entre la orden del corte y la de restablecimiento. Las demás mediciones de métricas no tienen una muestra garantizada cada 10 s: solo entran en la comparación con el bus.
- **`METRICAS` no se llena:** la ocupación inicial y la máxima de los dos streams frente a su capacidad, de `streams.csv` (una observación cada 5 s), y el incremento de `metricas_no_publicadas` de cada componente. Tienen que estar los dos streams en `streams.csv`: si falta uno, el resumen no dice "observado".

**Tablero:** `configuracion-efectiva.ps1` registra la corrida con `-Tablero cerrado`, y `registrar-tablero.ps1` anota la hora de apertura y la de cierre de cada una de las tres capturas (antes, durante y después) en `tablero.csv`. Rechaza una apertura repetida y un cierre sin apertura.

**Memoria de tshark (`Correr-Tshark`, `capturar-red.ps1`, `decodificar-captura.ps1`):** tshark corre con un límite propio, 1 GiB sin swap (`--memory 1g --memory-swap 1g`, `-LimiteTshark` para cambiarlo). La prueba de escala midió 757 MiB de memoria residente máxima con `-2` sobre 240.000 lecturas, el tamaño del corte de 1 h. El contenedor no se borra solo: al terminar se lee `State.OOMKilled` y recién después se borra. Antes de decodificar se registra la memoria libre de la estación (Windows) y de la máquina de Docker (`MemAvailable`), que es donde corre tshark.
- Tres fallos distintos, cada uno con su diagnóstico en la línea `decodificacion:` de `captura-<servicio>.txt`:
  - **OOM confirmado:** Docker informa `OOMKilled=true` (tshark corrió y el kernel lo mató por el límite; código 137).
  - **`docker run` no arrancó el contenedor:** códigos 125, 126 o 127 de `docker run`, y tshark no llegó a ejecutarse. Si Docker rechazó el contenedor antes de crearlo, no hay nada que inspeccionar y se dice así.
  - **tshark terminó con otro código.**
- Si tshark falla, por ejemplo porque Docker lo detuvo por falta de memoria, cae solo la decodificación. El pcap queda guardado, `captura-<servicio>.txt` dice `decodificacion: pendiente (motivo)` y `completa: no`, y `capturar-red.ps1` termina con código 0 para no cortar el ensayo.
- `corrida-corte.ps1` no corre `porcentaje-persistido.ps1` ni `analizar-corte.ps1`, que necesitan las lecturas. El cierre ya quedó guardado con el ensayo levantado (`guardar-cierre.ps1`, que corre siempre: simuladores detenidos, los dos adaptadores con `pendientes` en 0 y el piso de confirmación en la secuencia objetivo), y corre `metricas-del-corte.ps1`. El resultado queda `INCONCLUSO: decodificación pendiente` y el script termina con código 2, distinto del 1 de una corrida que no sirve.
- Se completa con el ensayo detenido, en la misma carpeta:
  1. `docker compose -p <proyecto> stop`, con los volúmenes intactos.
  2. `decodificar-captura.ps1 -Carpeta $c -Servicio nucleo` (y `adaptador-modbus` si hubo captura Modbus). Escribe las lecturas o los registros y `decodificacion-<servicio>.txt`, sin tocar `captura-<servicio>.txt`.
  3. `docker compose -p <proyecto> start influxdb` (solo ese servicio: sin núcleo ni persistencia no entra telemetría nueva), `porcentaje-persistido.ps1 -CierreGuardado cierre-guardado.csv` y `analizar-corte.ps1`. Toman el estado de `decodificacion-<servicio>.txt` (`Estado-Captura`, en `comun.ps1`). Con `-CierreGuardado`, el porcentaje no observa el cierre: copia el guardado a `cierre.csv` y anota de dónde salió, y solo exige el puerto de InfluxDB.
- `porcentaje-persistido.ps1` se detiene sin calcular si hay `captura-nucleo.txt` sin `lecturas-nucleo.csv`. Tampoco calcula si hay lecturas MQTT a la entrada del núcleo y falta la captura del broker, si está `mqtt-broker-info.txt` sin `mqtt-broker.txt` (o al revés), ni, con `-FuentesEsperadas`, si a una fuente esperada le falta su captura. Lo esperado de MQTT sale solo del broker: en A11 la entrada del núcleo hacía de respaldo, y ya no (revisión externa del paso 1). Una fuente esperada sin identidades deja el resultado INCONCLUSO y el total "sin calcular". `analizar-corte.ps1` deja INCONCLUSO el balance Modbus si la captura del adaptador no tiene registros decodificados.

**Respuestas crudas:** `Consultar-Influx-Guardando` (`comun.ps1`) guarda cada respuesta de InfluxDB tal como llegó, comprimida. La usan `analizar-corte.ps1` y `metricas-del-corte.ps1`. `Consultar-Influx` no cambió por fuera: solo se separó la lectura de la respuesta en `Series-De-Respuesta`.

| Script | Qué hace | Archivos |
|---|---|---|
| `comun.ps1` (A12) | `Escribir-Gz`, `Consultar-Influx-Guardando`, `Ns-De-Docker`, `Fila-Unica`, `Leer-Contadores`, `Incremento`, `Leer-Bloque-Modbus`, `Memoria-Libre`, `Decodificar-Pcap`, `Estado-Captura`, `Observar-Cierre`, `Leer-Cierre-Guardado`, `Nativo-Con-Plazo`, `Script-Con-Plazo`, `Restablecer-Si-Cortada`; plazos HTTP; límite de memoria de tshark; recorridos que escalan (abajo) | |
| `cortar-base.ps1` | Corta InfluxDB (`detener` o `pausar`) | `corte.csv`, `corte.txt` |
| `hitos-corte.ps1` (A12) | Suma `-Modo pausar`, la orden de restablecimiento, el arranque del contenedor los ms desde la orden, el cruce acotado por inicio y fin de cada lectura y el plazo de `docker compose` | `hitos.csv`, `sondeo.csv`, `persistencia.log`, `hitos.txt` |
| `capturar-red.ps1` (A12) | Suma `-Servicio adaptador-modbus`, `-LimiteTshark` y la decodificación pendiente | `captura-adaptador-modbus.*`, `registros-modbus.csv` |
| `decodificar-captura.ps1` | Decodifica después una captura pendiente | `lecturas-nucleo.csv` o `registros-modbus.csv`, `decodificacion-<servicio>.txt` |
| `guardar-cierre.ps1` | Observa y guarda el cierre (`Observar-Cierre`, `comun.ps1`, el mismo de `porcentaje-persistido.ps1`) | `cierre-guardado.csv`, `cierre-guardado.txt` |
| `porcentaje-persistido.ps1` (A12) | Suma `-CierreGuardado` y `-FuentesEsperadas`; MQTT solo del broker; el cierre pasó a `Observar-Cierre` sin cambiar sus reglas, salvo que sin `state.last_seq` o sin `ack_floor.stream_seq` no hay cierre | |
| `capturar-metricas.ps1` | `nats sub 'metricas.>'` durante la corrida | `metricas-bus-lista.txt`, `metricas-bus.txt`, `metricas-bus-info.txt` |
| `corrida-corte.ps1` | La corrida completa | `linea-de-tiempo.csv`, `procesos.csv`, `proceso-*.txt`, `<servicio>-corrida.log`, `corrida-corte.txt` |
| `analizar-corte.ps1` | Consulta completa, sobrantes, tramos, vaciado, balances y primer fallo | `influx-telemetria/`, `influx-telemetria.csv`, `tramos.csv`, `vaciado-adaptadores.csv`, `analisis-corte.txt`, y si hay, `sobrantes.csv`, `identidades-varios-puntos.csv`, `discrepancias-persistido.csv` |
| `metricas-del-corte.ps1` | Bus contra InfluxDB, huecos y ocupación de los streams | `influx-metricas/`, `influx-metricas.csv`, `metricas-series.csv`, `metricas-streams.csv`, `metricas-corte.txt`, y si hay, `metricas-comparacion.csv`, `metricas-huecos.csv` |
| `registrar-tablero.ps1` | Apertura y cierre del tablero | `tablero.csv` |
| `probar-herramientas-a12.ps1` | Las pruebas de esta sección | `resultados.txt` y una subcarpeta por caso |

#### Rendimiento: lo que no escalaba y cómo se corrigió

La primera prueba de escala (240.000 lecturas, el tamaño del corte de 1 h) tardó casi dos horas en procesar: 16 min para decodificar, 49 min para el porcentaje y 45 min para `analizar-corte`. En A11, 36.000 lecturas tardaban menos de un minuto: el tiempo crecía mucho más rápido que los datos. Se corrigió cómo se calcula, no qué se calcula, siempre en PowerShell.

| Dónde | Qué no escalaba | Corrección |
|---|---|---|
| `Comparar-Identidades` (`comun.ps1`), usada por el porcentaje y por `analizar-corte` | Cinco tuberías (`ForEach-Object`, `Where-Object`) por identidad; después, dos `New-Object` y dos llamadas a funciones por identidad | Un bucle `foreach` sin tuberías, sin `New-Object` y con las conversiones de `Texto-Real` y `Hora-De-Ns` escritas en el bucle, con las mismas operaciones |
| `Consultar-Puntos` (`comun.ps1`) | `Group-Object` y un `Sort-Object` por grupo para el primer y el último timestamp; un `New-Object` por punto | Una pasada con un diccionario (primero y último por fuente y activo) y `::new()` |
| `Bytes-De-Hex` (`comun.ps1`) | Un bucle de PowerShell por byte de cada cuerpo | `SoapHexBinary` de .NET Framework, con la misma validación previa |
| Final de `porcentaje-persistido.ps1` | Una docena de `Where-Object` sobre todas las filas para el resumen | Una pasada que cuenta por fuente y estado; el total con la clave `*`, que no puede ser el nombre de una fuente |
| `analizar-corte.ps1` | `Where-Object` y `ForEach-Object` sobre todas las filas; `Group-Object` de los registros Modbus por respuesta | Bucles `foreach`, una sola pasada para los balances y un diccionario por respuesta |

**Tiempos por grupo de etapas, antes y después** (prueba de escala, mismos datos sintéticos). El "antes" no se volvió a correr. Sale de la hora de modificación de los archivos que la corrida lenta fue escribiendo al terminar cada grupo (`escala-lenta-archivos.txt`, en `2026-11-30_061734-medicion-etapas`). Esa versión era la de HEAD en las funciones corregidas, más los cambios de A12 sin commit de ese momento, que no las tocaban. El "después" sale de la misma forma, de la carpeta `2026-11-30_062425-prueba-escala`.

| Grupo de etapas | Antes | Después |
|---|---|---|
| Decodificación (`Lecturas-De-Pcap`: tshark y PowerShell) | 16 min 19 s | 2 min 17 s |
| Porcentaje: conjunto esperado y cierre | 6 min 54 s | 1 min 14 s |
| Porcentaje: consulta a InfluxDB, comparación y `esperadas.csv` | 37 min 47 s | 2 min 1 s |
| Porcentaje: `persistido.csv` | 6 s | 3 s |
| Porcentaje: faltantes, cuentas y resumen | 4 min 27 s | 9 s |
| `analizar-corte`: carga de los CSV y consulta completa | 15 min 0 s | 1 min 2 s |
| `analizar-corte`: comparación, sobrantes, tramos | 30 min 3 s | 28 s |
| Total de los tres scripts (líneas MIDE de cada corrida) | 1 h 50 min | 7 min 16 s |

**Etapa por etapa, después de la corrección:** medidas con un cronómetro por etapa (`perfilar.ps1`, sobre los mismos datos), en `2026-11-30_061734-medicion-etapas`. La más larga es la consulta completa de `analizar-corte` (169 s); ninguna pasa de 3 minutos. Suma dos etapas que la escala no tiene: 36.000 mensajes MQTT sintéticos, una hora de los diez compresores, en 119 s, y 144.000 registros Modbus agrupados por respuesta, una hora de captura en la saturación, en 6 s. Una versión intermedia, sin tuberías pero con `New-Object`, dejaba `Comparar-Identidades` en 337 s y 610 s. `Group-Object` de los registros Modbus no se midió antes de cambiarlo: se reemplazó como los demás recorridos, y la etapa tarda 6 s. Con el mismo banco de 240.000 identidades, la final tardó 12,7 s contra 314,4 s, con las 240.000 filas iguales campo por campo (`banco-comparar-salida.txt`).

#### Cómo se verifica

Pruebas de las herramientas, sin el middleware ni un proyecto de ensayo, con el entorno principal bajado (la parte con contenedores usa 8086 y 8222). Corridas el 30/11/2026 en Windows PowerShell 5.1:

```powershell
$c = .\scripts\nueva-corrida.ps1 -Base docs\validation\resilience-tests -Escenario prueba-herramientas
.\scripts\probar-herramientas-a12.ps1 -Carpeta $c
$e = .\scripts\nueva-corrida.ps1 -Base docs\validation\resilience-tests -Escenario prueba-escala
.\scripts\probar-herramientas-a12.ps1 -Carpeta $e -Parte escala
$a = .\scripts\nueva-corrida.ps1 -Base docs\validation\resilience-tests -Escenario prueba-regresion-a11
.\scripts\probar-herramientas-a11.ps1 -Carpeta $a
```

- **Sin contenedores:** `Leer-Bloque-Modbus` con la configuración del repositorio (40 registros desde 0, 30 variables) y ante una línea inesperada, e `Incremento` con el mismo arranque, con un reinicio y con un componente o un campo faltante.
- **Con contenedores** (proyecto `prueba-a12-herramientas`, NATS e InfluxDB del `docker-compose.yml`, juguetes con datos inventados):
  - `Consultar-Influx-Guardando`: la respuesta comprimida, byte por byte, con °C en UTF-8, y sin sobrescribir.
  - `cortar-base` en los dos modos y con la base ya detenida.
  - `hitos-corte` en los dos modos, y con el modo que no corresponde al estado de la base. En la pausa, la persistencia de juguete mostró el 204 de telemetría antes que el de `/ping`.
  - `capturar-metricas`, con una captura completa y con una línea que no es una muestra.
  - `capturar-red -Servicio adaptador-modbus`.
  - **tshark con límite chico:** `capturar-red` con `-LimiteTshark 6m` (el mínimo que acepta Docker) en estas corridas; desde `2026-11-30_231351-prueba-herramientas-oom-16m`, con 16m (abajo).
    - Docker detuvo a tshark: `OOMKilled`, código 137.
    - La decodificación quedó pendiente, con el pcap guardado, `completa: no` y código 0.
    - `decodificar-captura.ps1` la completó después con 1g y los mismos registros, sin tocar `captura-adaptador-modbus.txt`. No decodifica dos veces sobre los mismos archivos.
  - `porcentaje-persistido` se detiene con la captura del núcleo pendiente.
  - `registrar-tablero`.
  - `analizar-corte`, con sobrantes de otro activo y fuera del rango esperado, una identidad en dos series, tramos, vaciado, balances y primer fallo, y con una discrepancia frente a `persistido.csv`, que lo deja INCONCLUSO.
  - `metricas-del-corte`.
- **Escala:**
  - **Datos:** un pcap sintético de 240.000 `POST /lecturas`, 71,1 MiB y 2,4 MiB comprimido.
  - **tshark con `-2` y el límite de 1g sin swap:** 757 MiB de memoria residente máxima, 804 MiB de uso máximo del cgroup (con la caché de páginas), código 0, sin OOM.
  - **Memoria libre antes de decodificar:** 3.853 MiB en la estación y 6.632 MiB en la máquina de Docker, con el proyecto de prueba levantado.
  - **Decodificación completa:** 137,5 s, con 1.170 MiB de memoria pico de PowerShell.
  - **Porcentaje:** 240.000 de 240.000, en 207 s, con 1.972 MiB.
  - **`analizar-corte`:** 0 sobrantes, en 92 s, con 2.332 MiB.
  - **Respuestas crudas de la consulta completa:** 7,9 MiB, 0,8 MiB comprimidas, la mayor de 0,6 MiB.
  - **Los tres CSV de 240.000 filas** (`lecturas-nucleo.csv`, `esperadas.csv` y `persistido.csv`, 99 MB) no están en el repositorio. El `LEEME.txt` de la carpeta tiene el tamaño en bytes, las filas y el SHA-256 de cada uno, el comando para regenerarlos y el resultado verificado. Regenerados no dan el mismo hash, porque los timestamps salen de la hora de la corrida.
- **Regresión de A11:** los cambios tocan `comun.ps1`, `capturar-red.ps1` y `porcentaje-persistido.ps1`, que usa A11. `probar-herramientas-a11.ps1` completo dio 75 casos y 0 fallas, igual que en A11.

Resultado antes de la revisión externa (las pruebas se repitieron después de los cambios de la prueba del orquestador, abajo; las corridas posteriores a la revisión están en «Revisión externa del paso 1»):
- **A12:** 21 casos y 0 fallas, en `2026-11-30_190400-prueba-herramientas`. Antes, en `2026-11-30_063405-prueba-herramientas`, también 21 y 0.
- **Escala:** 11 líneas, sin fallas, en `2026-11-30_062425-prueba-escala`. No se repitió: los cambios posteriores no tocan lo que mide.
- **Regresión de A11:** 75 casos y 0 fallas, en `2026-11-30_185934-prueba-regresion-a11`. Antes, en `2026-11-30_061721-prueba-regresion-a11`, también 75 y 0.

Los archivos de entrada de los casos son datos de prueba, no resultados de un ensayo.

**Fallas encontradas al probar, corregidas antes de la corrida final:**
- Compose ignora `stop`, `pause`, `start` y `unpause` sobre contenedores que no creó: la base de prueba tiene que salir del `docker-compose.yml`.
- `nats sub` tiene abierto el archivo de la captura de métricas: se lee en modo compartido.
- En la prueba, el script del publicador de métricas quedó sin salto de línea final y no publicaba nada.
- El tamaño de la respuesta cruda se comparaba en caracteres, y °C ocupa dos bytes.
- La escala leía la salida de un proceso que todavía la tenía abierta.
- **Corrida `2026-11-30_062008-prueba-herramientas` (queda como evidencia, 3 fallas):**
  - Dos casos de `hitos-corte`: la persistencia de juguete, al arrancar, se quedaba hasta 5 s esperando mensajes. Si la prueba cortaba y restablecía la base en ese tiempo, el juguete no veía el fallo. Ahora consume solo al volver de un fallo, y la prueba espera su primera línea antes de cortar.
  - Un caso de `analizar-corte` (999 ms en lugar de 1000): la prueba armaba las horas de Docker dividiendo nanosegundos en `double`, que cerca de 1,8·10¹⁸ tiene 256 ns de resolución, y `Floor` restaba un milisegundo según el instante. Ahora divide en `decimal`. La misma cuenta estaba en `hitos-corte.ps1`, en la hora del arranque del contenedor, y en el `--since` de los logs de `corrida-corte.ps1`: se corrigió igual.
- **Corrida `2026-11-30_185528-prueba-herramientas` (queda como evidencia, 1 falla):** `capturar-metricas` capturó las muestras 13 a 29, todas seguidas, y la prueba pedía al menos 20. El publicador de juguete arranca antes que la suscripción, y cuántas muestras se pierden al principio depende de lo que tarde en lanzarse PowerShell. Ahora la prueba exige al menos 5 y todas seguidas desde la primera capturada, que es lo que asegura la lista.

#### Prueba del orquestador sobre el stack real

`corrida-corte.ps1` de punta a punta, con el `docker-compose.yml` del repositorio, en el proyecto descartable `prueba-a12-orquestador` (volúmenes propios, `COMPOSE_PARALLEL_LIMIT=1`, sin otro entorno en los puertos). No son escenarios de A12: los tiempos son cortos y solo prueban el orquestador. Corridas el 30/11/2026:

```powershell
.\scripts\corrida-corte.ps1 -Carpeta $c -Proyecto prueba-a12-orquestador -Modo detener -SegundosAntes 120 -SegundosCorte 120 -SegundosDespues 120 -PlazoHitosSegundos 120 -DrenajeMaximoSegundos 120
.\scripts\corrida-corte.ps1 -Carpeta $c -Proyecto prueba-a12-orquestador -Modo pausar -SegundosAntes 120 -SegundosCorte 60 -SegundosDespues 120 -PlazoHitosSegundos 120 -DrenajeMaximoSegundos 120 -LimiteTshark 6m
```

| Carpeta | Qué probó | Resultado |
|---|---|---|
| `2026-11-30_175751-prueba-orquestador-detener` | Detención de 2 min | Llegó al cierre con código 0, pero el vaciado de Modbus decía "vació" a −112 s del restablecimiento. Se corrigió la regla (arriba, en los tiempos). Queda como evidencia de la falla |
| `2026-11-30_181437-prueba-orquestador-detener-2` | La misma, repetida | Código 0, "completa". Modbus 11.310 de 11.310, MQTT 11.280 de 11.280, 0 sobrantes, tramos al 100 %, 650 muestras del bus iguales en InfluxDB, `TELEMETRIA` al 3,02 % y `METRICAS` al 0,24 % de su capacidad |
| `2026-11-30_182721-prueba-orquestador-pausa-decodificacion` | Pausa de 1 min con `-LimiteTshark 6m` | Terminó "completa" y decodificó con 1g: el límite no llegó a tshark. `corrida-corte.ps1` carga `comun.ps1` después de leer sus parámetros, y `comun.ps1` pisaba `$LimiteTshark` con `'1g'`. Ahora `comun.ps1` lo pone solo si no está definido. Queda como evidencia de la falla |
| `2026-11-30_184010-prueba-orquestador-pausa-decodificacion-2` | La misma, repetida, y su cierre posterior | Ver abajo |

**Pausa con decodificación postergada (`2026-11-30_184010-...-2`, con su `LEEME.txt`):**
- **Primer resultado:** código 2 y `INCONCLUSO: decodificación pendiente`. tshark salió con código 137 y Docker informó `OOMKilled=true`. El pcap quedó guardado, y no hubo `porcentaje.txt` ni `lecturas-nucleo.csv`: no se publicó un porcentaje calculado solo con MQTT. El cierre quedó guardado con el ensayo levantado: alcanzado, con piso y objetivo en 93.900.
- **Sin telemetría nueva:** `docker compose stop` de los diez servicios, `decodificar-captura.ps1` con 1g (18.990 lecturas, 0 problemas, `OOMKilled=false`) y `docker compose start influxdb`. La base tenía 47.100 puntos de `modbus-01` y 46.800 de `mqtt-01` antes de detener el ensayo, y los mismos con solo InfluxDB arrancada.
- **Resultado posterior** (`-CierreGuardado`): Modbus 9.510 de 9.510, MQTT 9.480 de 9.480, total 18.990 de 18.990, 0 sobrantes y tramos al 100 %.
- **Por otro camino** (`verificar-por-fuente.ps1`, herramienta de la carpeta):
  - Modbus: 9.510 lecturas a la entrada del núcleo, 9.510 identidades, 9.510 correctas y 9.510 puntos en la ventana.
  - MQTT: 3.160 mensajes del broker por 3 campos dan 9.480 identidades, con 9.480 correctas y 9.480 puntos.

Al terminar se borraron los contenedores y los volúmenes de `prueba-a12-orquestador` (`docker compose down -v`), y nada más.

#### Revisión externa del paso 1

Once hallazgos, verificados por Santiago contra el código y aplicados todos, cada uno con un caso de prueba (30/11/2026):

| Hallazgo | Qué cambió | Caso que lo reproduce |
|---|---|---|
| 1. Captura ausente | El orquestador exige los informes y los datos de las capturas obligatorias; si falta uno, no calcula el porcentaje y queda INCONCLUSO. `porcentaje-persistido.ps1` nunca toma MQTT de la entrada del núcleo, y con `-FuentesEsperadas` no calcula si a una fuente le falta su captura | `porcentaje-mqtt-sin-broker`, `porcentaje-sin-captura-broker`, `porcentaje-sin-mqtt-broker` |
| 2. `last_seq` ausente | `Observar-Cierre` y el drenaje inicial comprueban `state.last_seq` y `ack_floor.stream_seq` antes de convertirlos | `Observar-Cierre` con `/jsz` inventado, sin cada campo y con los dos |
| 3. Plazos | `-TimeoutSec` en `/jsz` y en las consultas; `docker compose` y scripts hijos con plazo; restablecimiento de emergencia en el `finally`, por el estado del contenedor | `Script-Con-Plazo` con un script colgado; `emergencia`: consulta con la base en pausa (falla a los 2 s), script colgado cortado y base reanudada una sola vez |
| 4. Escritura tardía | En una pausa, `analizar-corte.ps1` la declara indeterminada y deja lo que sí se acredita | `analizar-vaciado-pausa` |
| 5. Cruce del piso | Cada lectura con inicio y fin; el cruce entre el inicio de la última por debajo y el fin de la primera que alcanza; sin hito si el piso ya estaba en el objetivo | `corte-detener` (cotas) y `corte-sin-atraso` |
| 6. Duración del corte | La pedida y la efectiva | `analizar` (100 s) y la corrida del orquestador (120 s pedidos, 128,2 s efectivos) |
| 7. Ventana del análisis | El fin es la hora del cierre guardado | `analizar`: un punto de otro activo después del cierre no es sobrante |
| 8. Vaciado | Muestras a los dos lados y el mismo `arranque`; un reinicio no es vaciado; sin muestras posteriores, "sin observación". Después, por ajuste de Santiago: dos muestras positivas antes de la orden, separadas hasta 15 s | `analizar-vaciado-pausa`, `analizar-vaciado-dos-muestras` |
| 9. Métricas ausentes en el corte | Solo los instantes esperados dentro del corte; la prueba pasó de exigir dos a uno | `metricas` |
| 10. Cobertura de métricas | Ausentes en toda la ventana para las cinco series esperadas, con los bordes; `TELEMETRIA` y `METRICAS` obligatorios en `/jsz` | `metricas` (una serie que deja de publicar y dos sin muestras) y `metricas-pendiente` (sin `TELEMETRIA`) |
| 11. Cierre de `METRICAS` | Antes de comparar, el piso de `persistencia-metricas` hasta la última secuencia; si no llega, "pendiente" | `metricas` (alcanzado) y `metricas-pendiente` (un mensaje sin confirmar) |

**Resultados:**
- **A12:** 30 casos y 0 fallas, en `2026-11-30_220346-prueba-herramientas-codex`.
- **A12, con la regla de vaciado de dos muestras:** 33 casos, 32 pasan y 1 falla, en `2026-11-30_230400-prueba-herramientas-vaciado`. Pasan los dos casos nuevos:
  - `0 → 30 | 0`: el 30 aislado deja el tiempo vacío.
  - `8 → 15 | 4 → 0`: da 15.000 ms.

  Los casos existentes de vaciado se ajustaron para tener dos muestras antes de la orden: el positivo, el reinicio y el que no tiene muestras posteriores. La falla es el caso de tshark con 6m, no la regla de vaciado: esta vez Docker no llegó a crear el contenedor. runc no pudo aplicar el límite de 6m sin swap ("device or resource busy" al escribir `memory.memsw.limit_in_bytes`), y `docker run` salió con código 125 en lugar de que Docker detuviera a tshark por falta de memoria (137). En las tres corridas anteriores dio 137. La carpeta queda intacta.
  - **Qué acredita:** en `capturar-red.ps1`, con el 125 la decodificación quedó pendiente, el pcap comprimido se conservó y `decodificar-captura.ps1` lo completó después (ese caso pasó).
  - **Qué no acredita:**
    - El diagnóstico decía "tshark falló (código 125)", cuando tshark no llegó a ejecutarse.
    - Si Docker rechazaba el contenedor antes de crearlo, `docker inspect` fallaba y tapaba el 125.
    - `corrida-corte.ps1` nunca se había probado con un 125: su decodificación pendiente solo se había visto con un OOM real (`2026-11-30_184010-...-2`).
- **A12, OOM a 16m y `docker run` fallido:** 34 casos y 0 fallas, en `2026-11-30_231351-prueba-herramientas-oom-16m`.
  - **El caso del OOM pasó a 16m:** Docker informó `OOMKilled=true` y código 137, la decodificación quedó pendiente, el pcap comprimido se conservó y `decodificar-captura.ps1` lo decodificó con 1g.
  - **`Correr-Tshark` distingue el 125 del OOM** y no exige `docker inspect` para diagnosticarlo. Dos casos nuevos lo prueban con `-LimiteTshark 1m`, que Docker rechaza siempre con 125 ("Minimum memory limit allowed is 6MB"), sin crear el contenedor:
    - `captura-docker-run-125`: `capturar-red` deja la decodificación pendiente con el diagnóstico del 125 (sin OOM), conserva el pcap, y se decodifica después.
    - `orquestador-docker-run-125`: parte nueva `-Parte orquestador`, incluida en `todo`. Usa el stack real en el proyecto descartable `prueba-a12-orquestador-125`, con 15 s antes, 10 s de corte y 15 s después. `corrida-corte.ps1` llega al cierre, conserva `captura-nucleo.pcap.gz`, deja la decodificación pendiente con el diagnóstico del 125, guarda el cierre (alcanzado) y termina INCONCLUSO con código 2, sin `porcentaje.txt`, `persistido.csv` ni `analisis-corte.txt`. Después `decodificar-captura.ps1` decodifica el pcap. El proyecto se baja con sus volúmenes al terminar.
- **Regresión de A11:** 75 casos y 0 fallas, en `2026-11-30_221432-prueba-regresion-a11-codex`. La corrida anterior, `2026-11-30_220838-prueba-regresion-a11-codex`, queda como evidencia de una falla del juguete de A11: `capturar-red` vio y decodificó bien 3 paquetes, pero la cuarta petición nunca salió. El servidor de juguete vuelve a lanzar `nc -l` después de cada conexión, y si el cliente llega antes, la conexión se rechaza. El cliente ahora reintenta (`probar-herramientas-a11.ps1`, solo la prueba).
- **Orquestador:** detención de 2 + 2 + 2 min, `2026-11-30_221846-prueba-orquestador-detener-codex`, con su `LEEME.txt`. Código 0, "completa". Pasa por los cambios 1, 2, 3, 6 y 7: modbus-01 11.220 de 11.220, mqtt-01 11.190 de 11.190, ventana hasta el cierre guardado, 120 s pedidos y 128,2 s efectivos, cierre de `METRICAS` alcanzado, las cinco series con 0 ausentes y 0 sobrantes. Volúmenes de `prueba-a12-orquestador` borrados al terminar.

**Límites de esta verificación:**
- El vaciado con una sola muestra no distinguía una consulta en curso de una cola: lo resolvió la regla de dos muestras (arriba). Con resolución de 10 s, una cola que se vacía en menos que el intervalo entre dos muestras queda "sin tiempo".
- El caso del OOM usa 16m, un valor verificado en esta estación: alcanza para que el contenedor arranque y tshark muera al leer el pcap. Con 6m, una vez runc no pudo ni crear el contenedor (código 125).
- El restablecimiento de emergencia no cubre que el proceso del orquestador se mate desde afuera: cubre los plazos vencidos, las excepciones y Ctrl+C.
- La prueba del orquestador no usó `-CapturarModbus` ni capacidades reducidas: el balance Modbus de la saturación y el vaciado con pendientes al restablecer se probaron solo con datos inventados (`analizar-corte`, en las pruebas con contenedores).
- Las corridas del orquestador duraron unos 13 a 15 minutos cada una. El escenario de 1 h no se probó entero: su procesamiento sí, con la prueba de escala.
- La escala usa una sola fuente (Modbus por el pcap). Los mensajes MQTT a esa escala se midieron solo en `perfilar.ps1`.
- `metricas-del-corte.ps1` no se midió a la escala de 1 h. Se esperan unas 6.000 muestras, con pocos grupos.

### A13, paso 1. Herramientas del análisis de métricas

Plan aprobado el 02/12/2026: tres corridas de régimen nominal de 60 minutos, con 5 minutos previos de estabilización, cada una en su proyecto Compose con volúmenes nuevos (`ensayo-a13-1`, `-2` y `-3`), tablero cerrado. Mide latencia de ingesta, eventos por segundo y recursos (anteproyecto, VII.B). El porcentaje persistido lo acreditó A11, y los tiempos de recuperación y el buffer, A12: en estas corridas no hay capturas de red, que cargarían la estación.

#### Qué se decidió

**Ventana de medición (`corrida-regimen.ps1`):** dos marcas explícitas en `linea-de-tiempo.csv`, "Inicio de la medición" y "Fin de la medición", con la hora de la estación. La estabilización queda antes (desde el arranque de los simuladores) y el drenaje, después (simuladores detenidos, adaptadores con `pendientes` en 0). Recursos, tasas y latencia se calculan solo dentro de esas marcas.
1. Configuración efectiva con 0 diferencias y datos de la estación (`datos-estacion.ps1`).
2. Simuladores detenidos y drenaje: la corrida empieza desde un estado quieto, como en A12.
3. Observadores: `muestrear-recursos.ps1` (una toma cada 5 s más lo que tarda `docker stats`) y `observar-streams.ps1` (cada 10 s). Se espera su primer archivo.
4. Simuladores en marcha y estabilización.
5. Marca de inicio y lectura del cgroup (`cgroup-recursos.ps1 -Momento inicio`).
6. Medición, marca de fin y lectura del cgroup de fin.
7. Simuladores detenidos y drenaje, fuera de la ventana. Terminan los observadores.
8. Logs, extracción de InfluxDB (`extraer-regimen.ps1`) y análisis (`analizar-regimen.ps1`, solo con archivos: se puede repetir sin servicios).

El orquestador copia las funciones de espera, lanzamiento y drenaje de `corrida-corte.ps1` sin la parte del corte, para no tocar el script con que se hicieron los ensayos de A12. Termina con código 0 si la corrida está completa y el análisis observado, 2 si el análisis quedó INCONCLUSO y 1 si la corrida no sirve.

**Cobertura:** cada número dice qué intervalo entró en el cálculo.
- **Tasas:** de la primera a la última muestra de contadores dentro de la ventana. Cada componente publica cada 10 s, así que quedan afuera hasta unos 10 s del principio y otros tantos del final.
- **Latencia:** solo los períodos de la persistencia que caen enteros dentro de la ventana. Se informan dos coberturas sobre la misma ventana nominal, en segundos y en porcentaje: la de las tomas de la persistencia y la de cada fuente (sus períodos observados o con solo excluidas).
- **Muestreo de recursos:** solo las tomas que empiezan y terminan dentro de la ventana. `muestrear-recursos.ps1` registra ahora `hora_fin` (cuando volvió `docker stats`), además de `hora` (cuando se pidió la toma). Las tomas que cruzan un borde se cuentan aparte. En un `recursos.csv` sin `hora_fin` (los de A12), cada toma se ubica por su `hora` y el análisis lo señala.
- **cgroup:** su propio intervalo, de la lectura externa de inicio a la de fin, que no coincide con la ventana nominal: cada lectura empieza alrededor de 1 s después de su marca (en la prueba corta, de 20:15:02,692 a 20:20:03,385, con la ventana de 20:15:01,825 a 20:20:01,837). `linea-de-tiempo.csv` guarda las marcas de cada lectura ("Lectura externa del cgroup", con la hora de la estación y `/proc/uptime`), y el análisis informa ese intervalo aparte. La CPU media del cgroup corresponde al tiempo efectivo entre sus dos lecturas.

**Tasa (pregunta 1):** la unidad es el evento de telemetría por segundo. Se distinguen:
- la carga nominal prevista (30 lecturas/s por fuente, A8);
- la observada en los adaptadores (`leidas`; una lectura es un evento cuando tiene mapeo);
- los eventos publicados por el núcleo (`publicadas`);
- los escritos por la persistencia (`escritos` del stream de telemetría).

Cada tasa es el incremento del contador acumulativo entre la primera y la última muestra de la ventana, sobre el tiempo entre sus timestamps. Si el componente se reinició en la ventana (cambió `arranque`), la tasa es "sin observación". Se informan también la mínima y la máxima entre muestras consecutivas. El contraste es la cantidad de puntos de `telemetria` con timestamp dentro de la ventana (`influx-telemetria-conteo.csv`): son lecturas tomadas en la ventana, no escritas en ella, y sus timestamps son del reloj de Docker. Rechazos, descartes, pendientes, fallos de escritura, reentregas y el consumidor (`/jsz`) son controles que interpretan la corrida.

**Latencia (pregunta 2):** la persistencia resume cada 10 s lo que confirmó desde su toma anterior (`cmd/persistencia/latencia.go` y `tomador.go`), con el mismo timestamp para los contadores y la latencia. La muestra con timestamp p cubre el período (q, p], con q la toma anterior. Las tomas salen de los contadores de la persistencia y de las muestras de latencia. Se distinguen:
- **observada:** la fuente tiene fila con eventos;
- **sin muestra de la fuente:** la persistencia tomó la muestra (hay contadores en ese instante) y la fuente no tiene fila. La toma acredita que hubo un resumen, pero no cuántos eventos de esa fuente hubo, así que no se afirma "sin observaciones" (revisión externa). El período queda en `regimen-ausencias.csv` ("muestra de latencia de la fuente", serie `latencia <fuente>`) y no entra en la cobertura de esa fuente;
- **solo excluidas:** fila con `eventos` en 0 y `excluidas` mayor que 0 (observaciones fuera del rango de `time.Duration`). El período se observó y cuenta para la cobertura de la fuente, pero no aporta latencia a la media ni a los percentiles;
- **muestra de métricas ausente:** dos tomas separadas por más de 15 s. La toma que sigue resume solo desde la anterior que se tomó, y esa no se conoce: su período se toma como sus últimos 10 s y el resto cuenta como ausente (redondeo(separación / 10 s) − 1).

Por fuente se informan:
- la media ponderada por eventos válidos: suma de `media_ns` × `eventos` sobre la suma de `eventos`, exacta salvo el truncado a nanosegundos de cada media;
- el máximo observado, con su ventana;
- una síntesis de los p95 por ventana (mínimo, mediana y máximo), rotulada "síntesis de las ventanas, no un p95 de la corrida": los percentiles de ventanas distintas no se combinan.

**Recursos (pregunta 3):** cada uno de los seis contenedores del middleware (NATS, InfluxDB, los dos adaptadores, el núcleo y la persistencia) contra su cuota efectiva (`contenedores.csv`), y el conjunto contra el presupuesto de A4, 4.7 (672 MiB y 2 núcleos). Grafana va aparte; Mosquitto y los simuladores, fuera.
- **Muestreo (`docker stats`):** CPU y memoria medias y máximas por contenedor. El pico conjunto es la suma de los seis en cada toma completa (los seis corriendo con dato), el máximo. Una toma incompleta queda fuera y se señala. El pico que encuentra el muestreo depende de su intervalo.
- **cgroup (`cgroup-recursos.ps1`):** el detalle va en el párrafo que sigue.

**cgroup v1:** Docker Desktop de la estación usa cgroup v1 (`docker info`: `CgroupVersion 1`, kernel `5.15.167.4-microsoft-standard-WSL2`), así que no hay `memory.peak` de cgroup v2. Los siete contenedores se leen desde afuera, con un solo comando, en un contenedor auxiliar descartable (`alpine:3.24.4`, la base de las imágenes propias, fijada por digest, sin red) que monta la jerarquía de cgroups de la máquina de Docker en solo lectura (`/sys/fs/cgroup`). De cada contenedor, en `/docker/<ID>` de cada controlador, se lee:
- `cpuacct.usage`: los ns de CPU usados desde que arrancó el contenedor;
- `cpu.stat`: `nr_periods`, `nr_throttled` y `throttled_time`. Son los períodos de 100 ms de la cuota (`cpu.cfs_quota_us` / `cpu.cfs_period_us`) y cuántos terminaron con el contenedor frenado;
- `memory.max_usage_in_bytes`: el máximo histórico desde la creación del cgroup, del uso total (caché de archivos y memoria del kernel incluidas). El auxiliar monta la jerarquía en solo lectura, así que el máximo se conserva y no se reinicia;
- `memory.failcnt`: los encuentros con el límite de memoria (cada vez que una carga de memoria chocó con el límite y el kernel tuvo que liberar, por ejemplo, caché). No es una terminación;
- `oom_kill` de `memory.oom_control`: las terminaciones de procesos por falta de memoria (OOM);
- `memory.usage_in_bytes`, `memory.limit_in_bytes`, los equivalentes `memsw` y la caché de `memory.stat`;
- `/proc/uptime` de la máquina de Docker, antes y después de las siete lecturas: el mismo reloj que cuenta la CPU, con centésimas de segundo. En la prueba, las siete lecturas entraron en 80 ms.

- **CPU media del intervalo del cgroup:** el incremento de `cpuacct.usage` sobre el tiempo de `/proc/uptime` entre las dos lecturas, tomando el punto medio de cada una. Corresponde a ese intervalo, no a la ventana nominal. Solo se calcula si las dos lecturas son del mismo contenedor y del mismo arranque: el mismo ID, el mismo `State.StartedAt` y una ruta de cgroup que termina en ese ID. Si no, queda "sin observación".
- **Máximo de memoria:** se guarda el máximo histórico en cada lectura. Si aumentó, el del fin es el "máximo alcanzado entre las dos lecturas del cgroup". Si quedó igual, entre las dos lecturas no se superó el máximo histórico inicial, y dos valores iguales no permiten determinar el pico exacto de ese intervalo. Para la ventana nominal vale el máximo muestreado de `docker stats`, y el total del middleware usa solo tomas enteras dentro de la ventana con datos válidos de los seis.
- **Por qué desde afuera:** la primera versión leía con `docker exec` dentro de cada contenedor. Eso le carga al contenedor medido la memoria y la CPU del `sh` y del `cat`, y su máximo de memoria puede subir por la lectura misma. En la primera prueba corta (`2026-12-02_183309-prueba-orquestador`, con su `LEEME.txt`), el máximo de los seis contenedores del middleware subió entre las dos lecturas, entre 0,08 y 5,6 MiB, y con esa lectura no se puede separar la carga del pipeline de la de la lectura. Desde afuera no se crea ningún proceso dentro de los contenedores medidos.
- **Qué mide cada memoria:** en esta estación, con cgroup v1, `docker stats` informa `memory.usage_in_bytes` menos `total_inactive_file` de `memory.stat`. Se comprobó el 02/12/2026 con NATS e InfluxDB de `prueba-a13-orquestador` (solo esos dos servicios arrancados), con tres pares de `docker stats` y lectura externa inmediata: NATS dio 6,13 MiB en `docker stats` y 6,13 a 6,14 MiB en el cálculo; InfluxDB, 62,11 y 62,11 MiB, y 60,86 y 60,86 MiB (la segunda toma coincidió con la lectura anterior, por la demora entre los dos comandos). El máximo histórico del cgroup, en cambio, es del uso total. En la prueba corta definitiva (`2026-12-02_201236-prueba-orquestador`), InfluxDB tiene:
  - **máximo histórico del cgroup:** 150,6 MiB en la lectura de inicio (20:15:02,692) y 153,3 MiB en la de fin (20:20:02,763). Es uso total, con 94,7 MiB de caché en la lectura de fin;
  - **uso sin la caché inactiva**, en la lectura de fin: 66,3 MiB (148,0 MiB de uso total menos `total_inactive_file`);
  - **máximo muestreado de `docker stats`** en la ventana nominal: 66,4 MiB. La toma posterior más cercana a la lectura de fin (de 20:20:07,103 a 20:20:10,274, fuera de la ventana) dio 66,3 MiB.

  En cgroup v1 la caché cuenta contra el límite del contenedor, y el kernel la libera cuando hace falta. Por eso un máximo histórico cercano al límite no es, por sí solo, una falta de memoria. Los encuentros con el límite se ven en `failcnt`, y las terminaciones por OOM, en `oom_kill`. (Los 126,6 y 47 MiB que figuraban antes eran de la primera prueba corta, leída con `docker exec`, y comparaban el uso total de una lectura con una toma de `docker stats` posterior. Se reemplazaron por las cifras de arriba.)

**Una observación que falta nunca es un cero.** Las ausencias quedan en `regimen-ausencias.csv`, con qué falta, de qué serie, entre qué horas, cuántas y por qué:
- muestras de contadores (huecos de más de 15 s, con los bordes de la ventana como observación);
- muestras de métricas de la persistencia (latencia) y períodos sin muestra de una fuente;
- tomas de `docker stats` fallidas (`muestras-ausentes.csv`) o incompletas;
- `hora_fin` faltante.

Con huecos, la tasa sigue siendo exacta, porque los contadores son acumulativos; lo que baja es la cobertura de la latencia. Si falta un número de una de las tres preguntas, el estado queda INCONCLUSO con el motivo. Esos números son una tasa, la latencia de una fuente, la CPU del cgroup de uno de los seis o el pico conjunto (ninguna toma completa).

**Datos de la estación (`datos-estacion.ps1`):** procesador, núcleos, memoria del equipo, sistema y Docker. De la máquina de Docker registra el kernel de WSL, la arquitectura, la CPU y la memoria asignadas y la versión de cgroup, y de cada imagen del proyecto, su arquitectura. Las condiciones de la estación se comprueban antes de cada corrida y no se registran en la carpeta de la corrida.

**Trampas de PowerShell 5.1 encontradas al escribir estas herramientas:**
- `R` es un alias de `Invoke-History`, y le gana a una función con ese nombre: la función de redondeo se llama `Redondear`.
- Las variables no distinguen mayúsculas. `$ventanaS` y `$ventanas` eran la misma variable, igual que una constante `$S` y el `$s` de un `foreach`. Además, el parámetro `$Nombre` de `Prueba` tapaba la variable `$nombre` del script dentro del bloque de la prueba.
- Un diccionario `[ordered]` indexado con una clave tomada de su propio `.Keys` intenta el indexador entero: se indexa con `[string]`.
- Con `powershell -File`, el argumento `nucleo,nats` llega como un solo texto: `cgroup-recursos.ps1` lo separa.
- En `docker ps --format`, una plantilla con comillas internas (`{{.Label "com.docker.compose.project"}}`) llega mal a `docker` desde PowerShell 5.1 y termina con `function "com" not defined`. El lanzador pide `{{.Labels}}` y busca la etiqueta del proyecto. Comprobar el código de salida evitó que la lista se tomara como vacía.

| Script | Qué hace | Archivos |
|---|---|---|
| `corrida-regimen.ps1` | La corrida completa, con las marcas de la ventana | `linea-de-tiempo.csv`, `procesos.csv`, `proceso-*.txt`, `<servicio>-corrida.log`, `corrida-regimen.txt` |
| `cgroup-recursos.ps1` | Contadores del cgroup al inicio y al fin, leídos desde un contenedor auxiliar | `cgroup-<momento>.csv`, `cgroup-<momento>-crudo.txt` |
| `datos-estacion.ps1` | Equipo y Docker | `estacion.txt` |
| `extraer-regimen.ps1` | Contadores, latencia y conteo de telemetría de InfluxDB, con las respuestas crudas | `influx-contadores.csv`, `influx-latencia.csv`, `influx-telemetria-conteo.csv`, `influx-regimen/` |
| `analizar-regimen.ps1` | Las tres preguntas, solo con archivos | `regimen-tasas.csv`, `regimen-latencia.csv`, `regimen-latencia-ventanas.csv`, `regimen-recursos.csv`, `regimen-ausencias.csv`, `regimen.txt` |
| `muestrear-recursos.ps1` (A13) | Suma la columna `hora_fin` | `recursos.csv` |
| `probar-herramientas-a13.ps1` | Las pruebas de esta sección | `resultados.txt` y una subcarpeta por caso |

#### Cómo se verifica

`probar-herramientas-a13.ps1` tiene dos partes:
- **`analisis`:** corre `analizar-regimen.ps1` sobre carpetas armadas con datos inventados de una corrida de 120 s, con el resultado esperado calculado a mano.
  - Una corrida completa: tasas de 30, 60 y 60 por segundo, media ponderada de 54,839 ms (con una ventana de 100 eventos a 200 ms), pico conjunto de 396 MiB y CPU del cgroup de 0,8 de 2 núcleos.
  - Una variante por cada observación que puede faltar: muestras de contadores ausentes; un reinicio; períodos de latencia sin muestra de la fuente, solo excluidas o con la muestra de métricas ausente; una sola fila MQTT faltante (la toma de la persistencia y la fila Modbus siguen; la cobertura de las tomas y la de Modbus quedan en 110 s y la de MQTT baja a 100 s, con el período identificado, y la media y los percentiles salen solo de las ventanas válidas); una toma incompleta y una fallida; un cgroup de otro contenedor; un `recursos.csv` sin `hora_fin`.
  - Que el análisis no sobrescribe.
- **`contenedores`:** usa un contenedor de juguete (`alpine:3.24.4`, la base de las imágenes propias) con 0,25 núcleos y 32 MiB sin swap, que gira sin parar.
  - `cgroup-recursos.ps1` lee desde afuera la cuota, el límite y su cgroup, y entre dos lecturas da cerca de 0,25 núcleos, con períodos frenados.
  - Un servicio ausente y un contenedor detenido quedan sin observación.
  - La columna `hora_fin` de `muestrear-recursos.ps1`.
  - `datos-estacion.ps1`.

**Pruebas:** 13 de 13 en `docs/validation/metrics-analysis/2026-12-02_211243-prueba-herramientas-codex`, con los casos de la revisión externa. La corrida anterior, `2026-12-02_201150-prueba-herramientas` (12 de 12), es de la versión previa del análisis.

**Prueba corta de punta a punta (`2026-12-02_201236-prueba-orquestador`):** `corrida-regimen.ps1` con el stack real, en `prueba-a13-orquestador`: 120 s de estabilización y 300 s de medición (300,012 s efectivos). Terminó con código 0, "completa", con el análisis observado y 0 observaciones ausentes. Contesta las tres preguntas:
- **Eventos por segundo:** 30,002 lecturas/s en cada adaptador, 60,004 eventos/s publicados por el núcleo y escritos por la persistencia (de 289,979 s, cobertura 96,66 %), y 29,999 por fuente en el contraste de InfluxDB. Sin rechazos, descartes ni reentregas.
- **Latencia:** Modbus, media ponderada de 65,241 ms y máximo de 126,977 ms; MQTT, 70,241 y 169,911 ms. Son 29 ventanas observadas por fuente.
- **Recursos:** CPU media del cgroup de los seis contenedores, 0,109 de 2 núcleos; pico conjunto muestreado de memoria, 137,6 de 672 MiB. Ninguno llegó al límite de memoria y no hubo OOM. El núcleo quedó frenado por la cuota en el 0,08 % de los períodos.

`docker stats` tomó una muestra cada 8,4 s en promedio, con 5 s pedidos. En la ventana, solo subió el máximo de memoria del cgroup de InfluxDB (su caché); el de los demás no superó el anterior.

**Observación ausente sobre datos reales:** `2026-12-02_201236-prueba-orquestador-variante-ausencias` copia los archivos de entrada de esa prueba, quita a mano muestras de contadores, una toma de la persistencia, una fila de latencia de MQTT y una fila de `docker stats`, y corre `analizar-regimen.ps1` (el detalle está en su `LEEME.txt`). Las cinco ausencias quedan en `regimen-ausencias.csv` con su intervalo. La tasa no cambia y lleva la nota, la latencia baja de cobertura y el pico conjunto informa la toma incompleta.

**La primera prueba corta (`2026-12-02_183309-prueba-orquestador`)** usó la lectura del cgroup con `docker exec` y queda como evidencia del cambio (su `LEEME.txt`).

**Reprocesamiento después de la revisión externa:** Un script de reprocesamiento copia las entradas guardadas (con el SHA-256 comprobado) a una carpeta nueva y corre el análisis actual. Los originales quedan como referencia.
- `2026-12-02_211338-reproceso-prueba-orquestador-codex`: las mismas tasas (`regimen-tasas.csv` idéntico), medias, máximos y p95. Cobertura: tomas de la persistencia 289,979 s (96,66 %), Modbus 289,979 s y MQTT 289,979 s.
- `2026-12-02_211339-reproceso-variante-ausencias-codex`: el período MQTT sin fila pasa de "sin observaciones" a "sin muestra de la fuente". Las tomas de la persistencia y Modbus cubren 279,979 s (93,32 %), y MQTT, 269,981 s (89,99 %): antes la cobertura era una sola, 93,32 %, para las dos fuentes. Las medias y los percentiles no cambian.

**Lanzador (copia en cada carpeta de corrida de la serie, `regimen.ps1`):** separa la corrida lógica (1, 2, 3) del intento. Cada intento usa el proyecto `<prefijo>-<corrida>-i<intento>`, con volúmenes nuevos: el número de intento es el primero cuyo proyecto no tiene contenedores ni volúmenes. Antes de medir, el lanzador comprueba las condiciones de la estación y que no haya otros contenedores en marcha. Si un control previo rechaza después de levantar el proyecto, el intento termina antes de medir. Su proyecto se detiene con `stop`, comprobando el código, y conserva los volúmenes. El intento siguiente de la misma corrida levanta otro proyecto, hasta un máximo de intentos. Comprueba el código de `docker ps`, `docker ps -a`, `docker volume ls`, `docker compose up` y `stop`: una consulta que falla termina la serie, porque no acredita una lista vacía. Si corre un contenedor de otro proyecto, la serie termina y lo nombra. La carpeta de un intento que mide lleva el nombre `<escenario>-corrida-<n>-intento-<k>` y un `intento.txt` con la corrida, el intento, el proyecto y los argumentos. Un parámetro del lanzador simula un rechazo de los controles previos, para probar el reintento. Se lanza desde una tarea programada con la ventana visible; al registrarla se muestran los argumentos efectivos antes de lanzarla.

**Prueba del lanzador:** en la prueba corta se simuló un rechazo de los controles previos. Ese intento terminó antes de medir. El siguiente usó otro proyecto con volúmenes nuevos y completó la medición. El resultado está en `2026-12-02_215649-prueba-corta-regimen-corrida-1-intento-3`, con 120 s de estabilización y 300,003 s de medición: código 0, "completa", análisis observado y 0 ausencias.

**Límites de esta verificación:**
- La prueba corta duró 5 minutos de medición. La hora entera no se probó, aunque el volumen del análisis es pequeño: unas 2.200 muestras de contadores y unas 3.000 filas de `docker stats`.
