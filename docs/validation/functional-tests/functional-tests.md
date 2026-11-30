# A11. Pruebas funcionales e integración

## 11.1. Alcance de la actividad

El anteproyecto prevé en la Fase IV la "ejecución de pruebas funcionales y de integración para verificar la trazabilidad e integridad del flujo de datos" (Sección VII.B). A11 las ejecuta sobre el prototipo de A7 a A10 y comprueba, además, la promesa de la Sección V.B: un diseño basado en el Modelo de Datos Canónico (MDC) que permita "incorporar nuevas fuentes de información sin modificar la lógica de procesamiento ya existente, en la medida en que su semántica sea representable dentro del esquema canónico".

Dos exclusiones de la Sección VIII.B acotan las pruebas. La validación "se realizará exclusivamente sobre datos simulados generados por los módulos de emulación", y no se incluyen controladores para "estándares de automatización propietarios que excedan los dos entornos simulados definidos para las pruebas de validación del prototipo". Por eso A11 trabaja con los dos simuladores de A8 (Modbus TCP y MQTT 5.0) y no con equipos reales. La traza MQTT y los tres casos controlados usan payloads que los scripts de prueba publicaron en el broker del entorno simulado, en lugar del simulador: son comprobaciones funcionales con entradas conocidas. El porcentaje persistido usa solo datos de los simuladores.

A11 responde tres preguntas en operación normal:
- **Integración:** si sumar la segunda fuente cambia el núcleo, la persistencia o el tablero.
- **Trazabilidad:** si un dato se puede seguir desde la fuente hasta InfluxDB.
- **Integridad:** qué porcentaje de los datos se persiste correctamente.

Quedan afuera las fallas y los cortes, que son de A12 ("fallas lógicas y cortes temporales del servicio de base de datos", Sección VIII.A), y la latencia, la tasa y los recursos, que mide A13.

## 11.2. Entorno y procedimiento

Todas las pruebas corrieron en una sola estación, en un proyecto de Docker Compose propio (`ensayo-a11`) con volúmenes propios, separado del entorno principal. Las horas son de la estación (-03:00). Las corridas, los comandos y los archivos de cada una están en el README de esta carpeta.

**La rama base es una reconstrucción.** Los dos adaptadores se escribieron juntos en A8, así que el historial del repositorio no tiene ningún momento con Modbus solo. Para tener ese punto de partida se armó la rama `a11-solo-modbus` (commit `b6853d8`), que sale del commit de referencia de A11 (`a2ab5a2`) y le quita todo lo de MQTT. En esa rama compilan el código y pasan `go vet` y las pruebas.

**Dos escenarios en el mismo proyecto.** El escenario 1 levantó el pipeline completo desde la rama base, solo con Modbus. El escenario 2 volvió a `main` en la misma carpeta y sumó MQTT al pipeline en marcha: creó solo los tres servicios nuevos (simulador, broker y adaptador) y reinició el núcleo para que leyera el mapeo nuevo, porque los mapeos se leen al arrancar (A5, 5.4).

**Herramientas de observación, fuera del middleware y del camino del dato:**
- tcpdump 4.99.6 captura el tráfico de un contenedor, y tshark 4.6.9 (Wireshark) lo decodifica. Corren en contenedores aparte, sin límite de recursos. Se usan en la entrada del núcleo, donde se ve cada lectura tal como la envía el adaptador, y en el simulador Modbus, donde se ven las respuestas con los registros crudos.
- `mosquitto_sub` corre dentro del contenedor de Mosquitto, que es parte del entorno simulado, y registra lo que publica la fuente MQTT, antes del adaptador.

**Una detención externa entre los dos escenarios.** Después del escenario 1, los siete contenedores se detuvieron en el mismo segundo, con código 255 y sin terminación por memoria. La causa no quedó registrada. Se volvieron a arrancar sin recrearlos: siguieron siendo los mismos contenedores, con las mismas imágenes. La comparación del escenario 2 se hace contra una foto tomada después de ese reinicio, para no confundir los arranques de la detención con los del escenario 2.

## 11.3. Integración de la segunda fuente

A4, 4.4 anticipó qué hacía falta para sumar una fuente: «su adaptador, su archivo de mapeo y su contenedor en el archivo de Compose». El diff entre la rama base y `a2ab5a2` toca 18 archivos:

| Grupo | Archivos | Previsto en A4, 4.4 |
|---|---|---|
| Middleware | Código del adaptador MQTT (8 archivos, con sus pruebas), su mapeo y su servicio en `docker-compose.yml` | Sí |
| Middleware | La configuración del adaptador (qué topics y campos leer) y `go.mod`/`go.sum`, por el cliente MQTT que usan el adaptador y el simulador | No por separado |
| Entorno simulado | El simulador MQTT (3 archivos), la configuración de Mosquitto y sus dos servicios en `docker-compose.yml` | No aplica: es la fuente misma |
| Pruebas del núcleo | `cmd/nucleo/mapeo_test.go` | No |

Coincidió lo esencial: no cambió el código del núcleo, de la persistencia ni del tablero. Fuera de `mapeo_test.go`, esas carpetas no tienen diferencias entre la rama base y `a2ab5a2`, ni contra el commit en que corrió el escenario 2. Lo que A4 no nombró fueron dos cosas. La configuración del adaptador y la dependencia del cliente MQTT son parte natural de "su adaptador", aunque no figuran por separado. El otro hallazgo es `mapeo_test.go`: es la prueba que verifica que los mapeos desplegados cubren lo que producen los adaptadores, y tiene las fuentes escritas en el código. Sumar una fuente no cambia el código que se compila en el núcleo, pero sí esa prueba.

**El núcleo que procesa MQTT es el compilado sin MQTT.** El diff lo respalda, pero lo que acredita la reutilización es el estado de los contenedores. Comparados con la foto posterior a la detención externa:
- el núcleo, la persistencia y Grafana conservan el mismo contenedor y la misma imagen. Las del núcleo y la persistencia son las construidas en la rama base; Grafana usa la imagen oficial, fijada por digest;
- solo el núcleo tiene un arranque nuevo, el del reinicio de las 12:35:23, y la persistencia y Grafana mantienen el suyo;
- los únicos contenedores nuevos son los tres de MQTT.

Las dos fotos muestran qué servicio volvió a arrancar entre una y otra, no cuántas veces. Después del reinicio, el núcleo cargó los dos mapeos y recibió lecturas de las dos fuentes, unas 60 por segundo.

**El tablero no se tocó.** El tablero de telemetría lee las fuentes, los activos y las variables de las etiquetas del MDC. Con el mismo archivo, el panel de temperatura pasó de mostrar solo los diez equipos Modbus (Figura 11.1) a mostrar también los diez compresores MQTT desde las 12:35:23, todos en °C (Figura 11.2).

![Figura 11.1](2026-11-27_045859-escenario1-solo-modbus/tablero-antes.png)

*Figura 11.1. Tablero de telemetría en el escenario 1: panel de temperatura con la fuente `modbus-01` sola.*

![Figura 11.2](2026-11-27_123347-escenario2-dos-fuentes/tablero-despues.png)

*Figura 11.2. El mismo tablero en el escenario 2: se suman los compresores de `mqtt-01`, en la misma unidad.*

## 11.4. Trazabilidad de un dato por fuente

Para cada fuente se siguió un dato desde su origen hasta InfluxDB, con la identidad del evento (A5, 5.3: fuente, activo, variable y timestamp) como hilo. Los valores de los puntos se toman de la respuesta cruda de InfluxDB. La de la traza MQTT se guardó durante la corrida. Las de la traza Modbus y del ejemplo de A5 (11.6) se consultaron después, el 27/11 a las 14:03, arrancando solo el contenedor de InfluxDB del ensayo.

**Modbus (escenario 1).** La temperatura del primer equipo:

| Etapa | Lo observado |
|---|---|
| Registro en el simulador | Registro 0 con 65418 (16 bits sin signo), que como entero con signo es -118 |
| Lectura que entra al núcleo | Origen `holding:0`, valor -118, timestamp `1795766863848689407` |
| Mapeo | `equipo-1`, `temperatura`, °C, factor 0,1 |
| Evento en el bus | Identificador `modbus-01:equipo-1:temperatura:1795766863848689407`, valor -11.8 °C |
| Punto en InfluxDB | -11.8 °C en el mismo timestamp |

El registro no trae timestamp: el adaptador lo asigna al leer, y el núcleo completa la identidad. El registro 0 valía lo mismo en seis consultas seguidas; la consulta se identifica por la energía del mismo equipo, con un valor único en la captura y el mismo timestamp.

**MQTT (escenario 2).** Se publicó en el broker un payload con valores que el simulador no produce (1,2345 bar y 33,3333 °C) y un timestamp con dígitos por debajo del milisegundo, `2026-11-27T12:37:26.456123457-03:00`. Se lo eligió por ese contenido: hay uno solo en el broker.

| Campo del payload | Lectura que entra al núcleo | Evento y punto en InfluxDB |
|---|---|---|
| `presion_bar` 1,2345 | 1.2345 | `presion`, 123.44999999999999 kPa |
| `temperatura_c` 33,3333 | 33.3333 | `temperatura`, 33.3333 °C |
| `en_marcha` verdadero | 1 | `en_marcha`, 1 |

Las tres lecturas, los tres eventos y los tres puntos tienen el mismo timestamp, `1795793846456123457`, y la fuente `mqtt-01`. El 123.44999999999999 es 1,2345 × 100 en el formato de punto flotante del núcleo (A5, 5.3): el punto guarda exactamente el valor del evento.

La temperatura de un compresor MQTT y la de un equipo Modbus llegan a InfluxDB con el mismo nombre canónico (`temperatura`) y la misma unidad (°C), y cada una conserva su fuente y su activo. Es lo que pide uno de los objetivos específicos (Sección III.B): "configurando adaptadores para integrar fuentes de datos heterogéneas y unificar la información en un formato común".

## 11.5. Integridad: porcentaje de mensajes persistidos

El anteproyecto habla de "mensajes correctamente persistidos". La unidad que se cuenta es la del MDC: una identidad por evento. En la corrida de 10 minutos, cada mensaje MQTT del simulador trae tres mediciones y da tres identidades.

El porcentaje se calcula por identidades, no por contadores. Es la proporción de identidades esperadas que aparecen en InfluxDB con la misma unidad, el mismo timestamp y un valor dentro de la tolerancia, sobre el total de identidades esperadas únicas y válidas. Como el núcleo escala con punto flotante, el valor se acepta si cumple `|encontrado − esperado| ≤ 10⁻⁹ × máx(1, |esperado|)`.

Lo esperado se arma con el mapeo del repositorio, nunca con el evento que produjo el núcleo, y sale de un punto distinto según la fuente:
- **MQTT:** de lo que publicó la fuente, registrado en el broker. Cubre todo el camino, desde antes del adaptador hasta InfluxDB.
- **Modbus:** de lo que entró al núcleo, capturado en su red. En Modbus la identidad nace en el adaptador, que pone el timestamp al leer, y no hay un conjunto anterior que observar. Por eso el resultado de Modbus cubre desde la entrada del núcleo hasta InfluxDB. Lo anterior lo cuentan los contadores del adaptador: sin lecturas descartadas ni rechazadas. Registró además 19 consultas fallidas. La cadencia observada y las 623 consultas exitosas son compatibles con que esas 19 se produjeran después de detener el simulador (el cálculo está en el README).

**La corrida.** Diez minutos con las dos fuentes en operación normal. Al terminar se cerró la observación en tres pasos: se detuvieron los simuladores, se esperó a que los dos adaptadores informaran que no les quedaba nada por enviar y se esperó a que la persistencia confirmara todo lo que había en el stream de telemetría. Recién entonces se comparó con InfluxDB.

| Fuente | Lo esperado sale de | Identidades persistidas correctamente |
|---|---|---|
| `modbus-01` | La entrada del núcleo | 18.000 de 18.000 |
| `mqtt-01` | El broker (6.000 mensajes) | 18.000 de 18.000 |
| Total | | 36.000 de 36.000 (100 %) |

No hubo identidades faltantes, con otra unidad, con otro valor ni repetidas con valores distintos. Comparar las dos observaciones de MQTT dio 90 identidades vistas solo en el broker y 90 solo en la entrada del núcleo. Las del broker caen en los primeros dos segundos y las del núcleo en los últimos dos, porque la captura del broker empezó y terminó unos dos segundos antes que la del núcleo. Las del broker están en el denominador y figuran persistidas.

**El tablero se declaró abierto,** por las conexiones desde la estación a Grafana observadas al empezar la corrida. Esa observación es del inicio y no acredita los diez minutos completos.

## 11.6. Casos controlados

Después de la corrida, con los simuladores detenidos para no mezclarlos con la ventana medida, se publicaron tres payloads conocidos en el broker. Antes de publicar el ejemplo de A5 se comprobó que sus dos identidades no tuvieran puntos previos en InfluxDB. La repetición se publicó declarada como tal, byte por byte igual a la primera.

| Caso | Lo esperado | Lo observado | Dónde se ve |
|---|---|---|---|
| Ejemplo de A5, 5.6, tal cual (sin `temperatura_c`) | Dos puntos en `1794830400250000000`: 125 kPa y 1 | Dos puntos, 125 kPa y 1, uno por identidad | Respuesta cruda de InfluxDB (consultada después) y porcentaje (2 de 2) |
| El mismo payload, publicado otra vez (simula una reentrega QoS 1) | El núcleo lo recibe y JetStream lo reconoce como duplicado; los puntos no cambian | El núcleo recibió 4 lecturas, publicó 2 y reconoció 2 como duplicadas; siguen dos puntos | Contadores del núcleo |
| Timestamp sin zona horaria | El adaptador no envía nada de ese payload y rechaza los tres campos de medición configurados | Nada enviado; tres rechazos locales con el motivo "timestamp inválido" (el payload trae dos de los tres campos) | Log y contadores del adaptador |

Los rechazos locales del adaptador sumaron cinco: tres por el timestamp inválido y dos por el campo `temperatura_c`, que faltaba en las dos publicaciones del ejemplo de A5.

## 11.7. Síntesis y límites

| Pregunta | Respuesta | Dónde | Sección del anteproyecto |
|---|---|---|---|
| ¿Sumar MQTT cambia el núcleo, la persistencia o el tablero? | No; cambió la prueba de los mapeos desplegados | 11.3 | V.B |
| ¿Se puede seguir un dato de punta a punta? | Sí, en las dos fuentes | 11.4 | VII.B y III.B |
| ¿Qué porcentaje se persiste correctamente? | 100 % de 36.000 identidades | 11.5 | VII.B |
| ¿Se cumplen las reglas de A5 ante un payload repetido o inválido? | Sí | 11.6 | VII.B |

A11 aporta evidencia sobre una de las dimensiones de la brecha de A1, el MDC: representa la temperatura de Modbus y la de MQTT con el mismo nombre y la misma unidad. La brecha completa es la combinación de MDC, observabilidad y resiliencia sobre fuentes heterogéneas en el borde, que "no aparece cubierta en los antecedentes revisados". La resiliencia la ensaya A12, y la observabilidad construida en A10 sirve como evidencia en A12 y A13.

**Límites que se declaran:**
- **Una sola corrida** de cada escenario y una sola corrida de diez minutos.
- **La rama base es reconstruida**, no un momento real del historial.
- **El 100 % de Modbus empieza en la entrada del núcleo.** Lo anterior lo respaldan los contadores del adaptador, no una comparación por identidades.
- **Datos simulados** (Sección VIII.B), en una sola estación y en operación normal.
- **Una detención externa entre los dos escenarios**, de la que el pipeline volvió con los mismos contenedores.

Lo que queda para la Fase IV está planificado en el anteproyecto: A12 ensaya cortes de la base de datos y A13 mide la latencia, la tasa y los recursos.
