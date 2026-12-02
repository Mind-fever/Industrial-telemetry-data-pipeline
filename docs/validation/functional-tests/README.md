# A11. Pruebas funcionales e integración: corridas y evidencia

Evidencia y detalle del entregable de A11, [`functional-tests.md`](functional-tests.md). Las herramientas (captura, decodificación, porcentaje persistido) están descritas en `scripts/README.md`, sección "A11, paso 1", con sus pruebas.

## Corridas

| Carpeta | Qué es | Commit en que corrió | Resultado |
|---|---|---|---|
| `2026-11-26_151209-prueba-herramientas` | Pruebas de la primera versión de las herramientas (decodificador propio) | `a2ab5a2`, con los scripts sin commitear | 57 casos, 0 fallas; reemplazada por la siguiente |
| `2026-11-26_205633-prueba-herramientas-codex` | Pruebas de las herramientas con la revisión de Codex (tshark) | `a2ab5a2`, con los scripts que se commitearon después como `2c47235` | 75 casos, 0 fallas |
| `2026-11-27_045859-escenario1-solo-modbus` | Escenario 1: pipeline desde la rama base, solo Modbus; traza Modbus | `b6853d8` (`a11-solo-modbus`) | 5 controles de traza coinciden |
| `2026-11-27_123347-escenario2-dos-fuentes` | Escenario 2: MQTT sumado al pipeline en marcha; traza MQTT | `c928a77` (`main`) | 21 controles de traza coinciden; 0 diferencias de configuración |
| `2026-11-27_130339-persistido-10min` | Porcentaje persistido, 10 minutos con las dos fuentes | `d251156` (`main`) | 36.000 de 36.000 identidades |
| `2026-11-27_131606-casos-mqtt` | Tres casos MQTT controlados | `d251156` (`main`) | 7 controles coinciden |

Cada corrida guarda los scripts que la armaron (`traza-modbus.ps1`, `foto-contenedores.ps1`, `traza-mqtt.ps1`, `corrida-10min.ps1`, `corrida-10min-continuacion.ps1`, `casos-mqtt.ps1`), que usan los de `scripts/`.

**Respuestas crudas de InfluxDB consultadas el 27/11/2026, después de las corridas.** Los JSON de la traza Modbus y del ejemplo de A5 se consultaron el 27/11 a las 14:03:20 (-03:00), con solo el contenedor de InfluxDB de `ensayo-a11` arrancado, que después se volvió a detener:
- `2026-11-27_045859-escenario1-solo-modbus/traza-modbus/influx-respuesta-consultada-2026-11-27.json`: -11.8 °C en `1795766863848689407`;
- `2026-11-27_131606-casos-mqtt/influx-respuesta-a5-consultada-2026-11-27.json`: 125 kPa y 1 en `1794830400250000000`.

Cada una tiene al lado un `.txt` con la consulta y la hora.

## Reproducibilidad

- **Imágenes de los componentes propios:** el núcleo, la persistencia y el adaptador Modbus corrieron en los dos escenarios y en la corrida de 10 minutos con imágenes construidas en `b6853d8`, la rama base. El ID de imagen es el mismo en los tres `contenedores*.csv`; por ejemplo, el del núcleo es `sha256:b210bec4bafa…`. El simulador Modbus también. Las imágenes de MQTT se construyeron en `c928a77` (escenario 2). Grafana, NATS, InfluxDB y Mosquitto usan las imágenes oficiales fijadas por digest.
- **Los casos MQTT no tienen configuración efectiva propia.** Corrieron sobre el mismo despliegue que la corrida de 10 minutos: el campo `arranque` del núcleo y del adaptador MQTT es el mismo en `contadores-inicio.csv` de `2026-11-27_131606-casos-mqtt` y en los de `2026-11-27_130339-persistido-10min`.
- **"Archivos con cambios sin commit: 1" en `corrida.txt`** (corrida de 10 minutos). `configuracion-efectiva.ps1` cuenta las líneas de `git status --porcelain`. En ese momento la única novedad era la carpeta de la propia corrida, recién creada y sin commitear: `git status` la muestra como una sola línea.
- **La corrida de 10 minutos no guardó la respuesta cruda de InfluxDB.** El 100 % se contrasta contra `persistido.csv`, que tiene, por identidad, el valor esperado, el encontrado y la unidad encontrada.

**Las 19 consultas fallidas del adaptador Modbus (11.5).** Las dos muestras de contadores de la corrida de 10 minutos son de las 13:04:19,050 y las 13:15:29,012.
- Entre la primera muestra y la detención del simulador (13:14:41,809) pasaron 622,76 s. Con una consulta por segundo, eso da un máximo de 623 consultas.
- Entre las dos muestras, `leidas` creció 18.690. Con 30 lecturas por consulta, son 623 consultas exitosas, tantas como el máximo posible antes de la detención. Es un dato a favor de que las fallas sean posteriores, no una prueba: los contadores abarcan los dos lados de la detención y no fechan la primera falla.
- Después de la detención pasaron 47,2 s hasta la segunda muestra. Si las 19 fallas ocurrieron en esos 47,2 s, dan unas 0,40 por segundo, una cada 2,5 s aproximadamente.
- Lo que se afirma es que las cifras son compatibles con que las 19 fallas sean posteriores a la detención. No hay una serie de contadores más fina que lo confirme por separado.

## Límites de las herramientas

**La lectura de JSON del script no es la de Go.** El conjunto esperado de MQTT se arma con las reglas del adaptador, pero el script lee el JSON con `ConvertFrom-Json` de PowerShell 5.1. Coinciden en los payloads del simulador y de los casos controlados. Un payload que el script no puede leer deja el resultado INCONCLUSO y se lista aparte; en las corridas de A11 hubo 0. Un JSON que `ConvertFrom-Json` aceptara y Go rechazara no se detectaría. Por eso este límite no va al entregable: no cambió ningún resultado.

## Notas de las corridas

**Figuras 11.1 y 11.2 del informe (`figura-11-1-informe.png` y `figura-11-2-informe.png`, en las carpetas de cada escenario).** Se generaron el 02/12/2026, después de las corridas, a partir de los datos históricos guardados en el volumen de InfluxDB de `ensayo-a11`, con solo InfluxDB y Grafana de ese proyecto arrancados y detenidos al terminar. Las dos usan el mismo encuadre: `telemetria.json` sin cambios, vista del panel `temperatura` (`viewPanel`) con la barra de variables (Fuente y Activo en All, Variable en temperatura), tema claro, 900 × 700 px CSS y la misma escala, con los rangos originales del 27/11 (05:05 a 05:10 y 12:35 a 12:40, hora de la estación). La vista de panel único hace falta porque, con la altura del panel en el tablero, la leyenda de las 20 series de la 11.2 queda cortada. Antes se comprobó que el volumen tuviera los datos (3.000 puntos de temperatura de `modbus-01` en el primer rango, y 3.000 de `modbus-01` y 2.771 de `mqtt-01` en el segundo, que empieza a las 12:35:23). Las capturas originales, `tablero-antes.png` y `tablero-despues.png`, quedan como evidencia. Se regeneran con `scripts/capturar-grafana.mjs` (Chrome sin ventana y CDP).

### Escenario 1, solo Modbus (`2026-11-27_045859-escenario1-solo-modbus`)

**Pruebas de Go de la rama base:** `go-build.txt`, `go-vet.txt` y `go-test.txt` no identifican el comando, la carpeta ni la hora, y los dos primeros solo dicen "código de salida: 0". Se volvieron a correr en la carpeta principal, en `b6853d8` y con el árbol limpio, con `-p 1` porque `ensayo-a11` estaba arriba. Los archivos nuevos son `go-build-2.txt`, `go-vet-2.txt` y `go-test-2.txt`, y cada uno abre con el comando, la carpeta, `git rev-parse HEAD`, `git status --porcelain` (vacío) y la hora. Los tres terminaron con código 0. Un primer intento de esos tres archivos anotaba como código de salida el de un `echo` y no el del comando: se borró sin revisar y se generó otra vez.

**Traza Modbus (`traza-modbus/resumen.txt`):**
- **Las dos marcas de tiempo:** difieren en 0,145 ms. La captura marca el paquete en la interfaz del simulador, y el adaptador toma la hora cuando vuelve `ReadRegisters` (`cmd/adaptador-modbus/consulta.go`, líneas 42 a 54). Son dos relojes de dos puntos distintos del camino. `resumen.txt` dice que el adaptador puso el timestamp 0,145 ms después de la respuesta: se deja como está, porque es evidencia, y vale esta lectura.
- **La transacción elegida:** el registro 0 vale 65418 en las transacciones 190 a 195 (seis consultas; la 196 ya da 65417), así que ese control por sí solo no distingue si el script eligió otra. Una versión anterior de este README y del entregable decía "190 a 193" (revisión del juez y de Codex). La 191 queda confirmada por la energía, en forma independiente. Sus registros 2 y 3 dan 1 × 65536 + 34666 = 100202, un valor único en la captura, y la lectura `holding:2` con 100202 tiene el mismo timestamp que la de `holding:0` (`1795766863848689407`).

**Captura del tablero (`tablero-antes.png`):** es la segunda toma, con la barra de variables (`Fuente` en All), el rango de 05:05:00 a 05:10:00 y el panel `temperatura`, que solo tiene series de `modbus-01` en °C. La primera mostraba solo el panel `energia`, una variable que solo tiene Modbus y que no cambia al sumar MQTT. Se reemplazó por esta.

**Primer `up --build` fallido:** el primer `docker compose -p ensayo-a11 up -d --build --wait` falló al compilar las imágenes en paralelo: BuildKit cortó la conexión con "EOF" (`compose-up.txt`). El segundo intento compiló de a una imagen (`COMPOSE_PARALLEL_LIMIT=1`) y levantó los siete servicios sanos (`compose-up-2.txt`).

**Interrupción externa al ensayo, entre los dos escenarios:**
- Después de registrar el escenario 1, los siete contenedores de `ensayo-a11` terminaron en el mismo segundo, a las 05:20:27 (-03:00), con código 255 y sin terminación por memoria (`detencion-externa.csv`). La causa no quedó registrada.
- Se volvieron a arrancar a las 11:42:47 con `docker compose -p ensayo-a11 start` desde la carpeta principal, sin `up`, para no recrear contenedores (`compose-start.txt`).
- Los siete conservaron el mismo contenedor y la misma imagen, con un arranque nuevo (`contenedores-despues-del-reinicio.csv` y su comparación).
- Esa foto nueva es la base de comparación del paso 3.

**Log del núcleo cortado por la detención:**
- La detención dejó 577 bytes nulos en el archivo de log del núcleo, justo antes de la primera línea del arranque nuevo. `docker logs` no puede leer más allá de ese punto: leído desde el principio se detiene ahí, y desde el final no llega a la línea del mapeo.
- La línea está intacta en el archivo crudo, leído en solo lectura desde un contenedor (`nucleo-rearranque.txt`): "14:42:59 mapeo de modbus-01: 30 entradas".
- Los logs de los demás contenedores pueden tener el mismo problema. Un script que lea un log entero con `docker logs` (por ejemplo, `hitos-corte.ps1` con el de la persistencia) tiene que tenerlo en cuenta en este proyecto.

### Escenario 2, Modbus y MQTT (`2026-11-27_123347-escenario2-dos-fuentes`)

**Procedimiento:** desde la carpeta principal, ya en `main` (`c928a77`), con `ensayo-a11` corriendo:
1. `COMPOSE_PARALLEL_LIMIT=1 docker compose -p ensayo-a11 up -d --build --wait --no-recreate mosquitto simulador-mqtt adaptador-mqtt` (`compose-up-mqtt.txt`).
2. `docker compose -p ensayo-a11 restart nucleo` (`compose-restart-nucleo.txt`).

**Verificación previa (`verificacion-no-recreate.txt`):** el mismo `up` con `--dry-run` construye solo las imágenes de `adaptador-mqtt` y `simulador-mqtt`, y crea y arranca solo los tres servicios MQTT. Además, el hash de configuración de Compose de los siete servicios que corrían es igual al de su contenedor: aunque faltara `--no-recreate`, Compose no tenía nada que recrear.

**Lo que costó sumar la fuente (`diff-base.txt`, `reutilizacion.txt`):**
- `git diff b6853d8 a2ab5a2` toca 18 archivos: el adaptador y el simulador MQTT, la configuración del adaptador, el mapeo `mqtt-01.yaml`, `mosquitto.conf`, `docker-compose.yml`, `go.mod`, `go.sum` y `cmd/nucleo/mapeo_test.go`.
- Fuera de `mapeo_test.go`, `cmd/nucleo`, `cmd/persistencia`, `internal` y `deployments/grafana` no tienen cambios, ni contra `a2ab5a2` ni contra `HEAD`. El diff de `mapeo_test.go` está aparte, en el mismo archivo.

**Contenedores (`contenedores-despues-de-sumar-mqtt-comparacion.txt`):** comparados con `contenedores-despues-del-reinicio.csv`, el núcleo, la persistencia y Grafana conservan el mismo contenedor y la misma imagen. Solo el núcleo tiene un arranque nuevo (15:35:23 UTC); la persistencia y Grafana mantienen el suyo, igual que NATS, InfluxDB y los servicios Modbus. Los únicos nuevos son los tres servicios MQTT. El núcleo que procesa MQTT es el mismo contenedor, con la misma imagen, que se construyó en la rama base. Las dos fotos muestran qué servicio volvió a arrancar entre una y otra, no cuántas veces arrancó.

**Arranque del núcleo nuevo (`nucleo-reinicio.txt`):**
- Cargó `mapeo de modbus-01: 30 entradas` y `mapeo de mqtt-01: 30 entradas`, y en los 10 s siguientes recibió 638 lecturas, con las dos fuentes.
- La muestra de cierre del núcleo anterior dice `rechazadas=0`: ninguna lectura MQTT llegó al núcleo antes de que tuviera el mapeo.
- El log del adaptador MQTT lo explica (`adaptador-mqtt-arranque.txt`): se suscribió a las 15:35:23,61 y su primer envío, a las 15:35:23,68, cayó durante el reinicio del núcleo ("connection refused"). Quedó en el buffer y se entregó un segundo después.
- Con el orden aprobado (`up` y después `restart`), una lectura que llegara antes del reinicio habría recibido un 422 y se habría contado como rechazada (A5, 5.4). Esta vez no pasó por cómo cayeron los tiempos.

**Configuración efectiva:** 46 controles y 0 diferencias. En InfluxDB (`etiquetas.txt`) están las fuentes `modbus-01` y `mqtt-01`, `temperatura` tiene una sola unidad (°C) y aparecen los diez compresores.

**Traza MQTT (`traza-mqtt/resumen.txt`, script `traza-mqtt.ps1`):** coinciden los 21 controles.
- Se publicó en `planta/linea1/compresor-2` un payload con un timestamp con dígitos debajo del milisegundo (`2026-11-27T12:37:26.456123457-03:00`, es decir `1795793846456123457`) y valores que el simulador no produce (1,2345 bar y 33,3333 °C). El script lo eligió por ese contenido: hay uno solo en el broker.
- Las tres lecturas, los tres eventos (`mqtt-01:compresor-2:<variable>:1795793846456123457`) y los tres puntos tienen el mismo timestamp, la fuente `mqtt-01` y el valor y la unidad del mapeo (123,45 kPa, 33,3333 °C y 1).
- La temperatura MQTT usa el mismo nombre canónico y la misma unidad que la Modbus, con su propia fuente y activo.
- El evento trae 123.44999999999999, que es 1,2345 × 100 en float64, y la respuesta cruda de InfluxDB (`influx-respuesta.json`) trae el mismo número. El 123.45 que muestra `resumen.txt` para el punto viene de cómo PowerShell 5.1 convierte el número del JSON (pasa por `[decimal]`). El control lo compara con tolerancia y la respuesta cruda confirma el valor exacto.
- `nats sub` terminó por el plazo de 30 s, con código 143 (SIGTERM de `timeout`).

**Tiempo de tshark (`tshark-tiempos.txt`):** 2,4 s para las 2.373 tramas de la captura de la traza, con 0,8 s de arranque del contenedor. En el escenario 1, 581 tramas tardaron 5,0 s, con un arranque de 1,4 s. El tiempo depende más del arranque y del estado de la estación que de la cantidad de tramas: se mide a escala en el paso 4.

**Captura del tablero (`tablero-despues.png`):** la misma vista que `tablero-antes.png`: `Fuente` en All, un rango de 5 minutos (de 12:35:00 a 12:40:00) y el panel `temperatura`, con el mismo `telemetria.json`. Las diez series `modbus-01 / equipo-N` siguen desde el principio y, desde las 12:35:23, aparecen las diez `mqtt-01 / compresor-N`, todas en °C.

### Paso 4, porcentaje persistido en 10 minutos (`2026-11-27_130339-persistido-10min`)

**Condiciones:** las dos fuentes en operación normal. Configuración efectiva con 0 diferencias. El tablero se declaró abierto: había conexiones establecidas desde la estación al puerto 3000 de Grafana (`tablero-conexiones.txt`).

**Ventana:** la captura del broker quedó lista a las 13:04:21,958 y la de la entrada del núcleo a las 13:04:23,082. Las dos duraron 600 s.

**Resultado (`porcentaje.txt`):** 36.000 de 36.000 identidades esperadas, persistidas con la misma unidad, el mismo timestamp y el valor dentro de la tolerancia (100 %). La tolerancia es relativa, porque el núcleo escala con punto flotante: el valor se acepta si cumple |encontrado − esperado| ≤ 10⁻⁹ × máx(1, |esperado|). Son 18.000 de `modbus-01`, desde la entrada del núcleo, y 18.000 de `mqtt-01`, desde los 6.000 mensajes del broker. Sin faltantes, conflictos, identidades anteriores al inicio, lecturas no válidas ni mensajes no interpretados.

**Cierre (`cierre.csv`):**
1. Los simuladores se detuvieron a las 13:14:41.
2. Los dos adaptadores informaron `pendientes` en 0 en una muestra posterior.
3. El piso de confirmación de `persistencia` alcanzó la secuencia objetivo, 262.773.

**Cruce MQTT:** 90 identidades vistas solo en el broker y 90 solo a la entrada del núcleo. Caen en los bordes de las dos ventanas, porque la captura del broker empezó y terminó unos dos segundos antes que la del núcleo. Las "solo broker" son de los primeros 2 s (13:04:20,5 a 13:04:22,5) y las "solo núcleo", de los últimos 2 s (13:14:20,5 a 13:14:22,5). Las primeras están en el denominador y figuran persistidas.

**Primera ejecución cortada:**
- `corrida-10min.ps1` se cortó después de que las dos capturas quedaron listas (`salida-corrida-10min-primera-ejecucion.txt`). Su función `Lanzar` devolvía también la línea que anotaba en la bitácora, y la espera de los procesos falló.
- Las capturas son procesos aparte y siguieron sus 600 s.
- `corrida-10min-continuacion.ps1` retomó los pasos 3 a 5 sobre esos mismos procesos, identificados por el PID que había anotado la bitácora (46100 y 51348). Exigió `completa: si` en las dos capturas, detuvo los simuladores, calculó el porcentaje y tomó los contadores, sumando las líneas a la misma `bitacora.txt`.
- `corrida-10min.ps1` queda como se ejecutó.

### Paso 4, casos MQTT controlados (`2026-11-27_131606-casos-mqtt`)

Se corrieron después del porcentaje, con los simuladores detenidos, para que no se mezclaran con la ventana medida (script `casos-mqtt.ps1`). Coinciden los siete controles de `casos-resumen.txt`.
- **Ejemplo de A5:** el payload de A5, 5.6, tal cual, sin `temperatura_c`. `publicar-mqtt.ps1` comprobó que sus dos identidades no tenían puntos previos. Quedaron persistidas y correctas, con un solo punto cada una: 125 kPa y 1, en `1794830400250000000`.
- **Repetido** (simula una reentrega QoS 1: dos publicaciones explícitas del mismo payload, con `-RepeticionDe ejemplo-a5`): el núcleo recibió cuatro lecturas, todas con el timestamp de A5. Publicó 2 y reconoció 2 como duplicadas por el `Nats-Msg-Id`. Siguen dos puntos.
- **Timestamp inválido** (sin zona horaria): el adaptador no envió nada de ese payload. Sus rechazos locales subieron 5: tres por ese payload y uno por cada publicación de A5, por la falta de `temperatura_c` (`adaptador-mqtt-rechazos.txt`, con el motivo de cada uno).
- **El conteo informativo:** `porcentaje.txt` informa 2 campos que el adaptador rechazaría, no 5. El script cuenta los campos presentes en un payload con timestamp inválido, no los campos declarados que faltan.
- **Simuladores:** quedaron detenidos al terminar.

### Para el paso 3 (revisión de Codex del paso 2)

**Comparación de contenedores:** va contra la foto tomada después del reinicio (`contenedores-despues-del-reinicio.csv`), no contra la primera. Tiene que mostrar que el núcleo, la persistencia y Grafana conservan los mismos IDs de contenedor e imagen, con un arranque nuevo solo en el núcleo y el mismo arranque en los otros dos. Que sigan siendo los mismos contenedores y la misma imagen es lo que sostiene que el núcleo que procesa MQTT es el compilado en la rama base. Las dos fotos muestran qué servicio volvió a arrancar entre una y otra, no cuántas veces arrancó el núcleo.

**Script de la traza MQTT** (y cualquier otro script de traza):
- un índice de encabezados del bus que distinga mayúsculas, y la comparación de `evento.fuente` con `lectura.fuente`;
- una espera de `nats sub` con plazo máximo: si no llegan los mensajes, el script termina con error en lugar de colgarse;
- la respuesta cruda de la consulta a InfluxDB guardada junto al resumen;
- la publicación elegida por un valor único del payload, no por "la última anterior al timestamp".
