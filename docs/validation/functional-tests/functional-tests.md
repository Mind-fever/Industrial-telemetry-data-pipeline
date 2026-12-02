# A11. Pruebas funcionales e integración

## 11.1. Alcance de la actividad

El anteproyecto prevé en la Fase IV la "ejecución de pruebas funcionales y de integración para verificar la trazabilidad e integridad del flujo de datos" (Sección VII.B). A11 las ejecuta sobre el prototipo de A7 a A10 y comprueba, además, la promesa de la Sección V.B: un diseño basado en el Modelo de Datos Canónico (MDC) que permita "incorporar nuevas fuentes de información sin modificar la lógica de procesamiento ya existente, en la medida en que su semántica sea representable dentro del esquema canónico".

Dos exclusiones de la Sección VIII.B acotan las pruebas. La validación "se realizará exclusivamente sobre datos simulados generados por los módulos de emulación", y no se incluyen controladores para "estándares de automatización propietarios que excedan los dos entornos simulados definidos para las pruebas de validación del prototipo". Por eso A11 trabaja con los dos simuladores de A8 (Modbus TCP y MQTT 5.0). La traza MQTT y los casos controlados usan payloads publicados en el broker del entorno simulado por los scripts de prueba. El porcentaje persistido usa solo datos de los simuladores.

A11 responde tres preguntas en operación normal:
- **Integración:** si sumar la segunda fuente cambia el núcleo, la persistencia o el tablero.
- **Trazabilidad:** si un dato se puede seguir desde la fuente hasta InfluxDB.
- **Integridad:** qué porcentaje de los datos se persiste correctamente.

Quedan afuera las fallas y los cortes, que son de A12 ("fallas lógicas y cortes temporales del servicio de base de datos", Sección VIII.A), y la latencia, la tasa y los recursos, que mide A13.

## 11.2. Entorno y procedimiento

Las pruebas corrieron en una sola estación, en un proyecto de ensayo separado del entorno principal. Las horas son de la estación (-03:00). La evidencia de cada corrida y su detalle están en el repositorio, junto a este capítulo.

**La base con Modbus solo es una reconstrucción.** Los dos adaptadores se desarrollaron juntos en A8, así que el historial del repositorio no tiene ningún momento con Modbus solo. Para tener ese punto de partida se reconstruyó una versión sin nada de MQTT, en la que el código compila y las pruebas pasan.

**Dos escenarios sobre el mismo despliegue.** El escenario 1 levantó el pipeline desde esa base, solo con Modbus. El escenario 2 sumó MQTT al pipeline en marcha (11.3).

**La observación queda fuera del middleware y del camino del dato.** Capturas de red en la entrada del núcleo, donde se ve cada lectura tal como la envía el adaptador, y en el simulador Modbus, donde se ven los registros crudos. Una suscripción al broker registra lo que publica la fuente MQTT, antes del adaptador.

## 11.3. Integración de la segunda fuente

A4, 4.4 anticipó qué hacía falta para sumar una fuente: «su adaptador, su archivo de mapeo y su contenedor en el archivo de Compose». Eso fue lo que cambió, junto con dos piezas que son parte natural del adaptador (su configuración de topics y campos, y la dependencia del cliente MQTT) y con el entorno simulado, que es la fuente misma (el simulador y el broker). El código del núcleo, de la persistencia y del tablero no cambió. La excepción es una prueba del núcleo: la que verifica que los mapeos desplegados cubren lo que producen los adaptadores tiene las fuentes escritas en el código, y hubo que adaptarla. Sumar una fuente no cambia el código que se compila en el núcleo, pero sí esa prueba.

**El núcleo que procesa MQTT es el compilado sin MQTT.** Al pipeline en marcha se incorporaron los tres servicios MQTT (simulador, broker y adaptador), y el núcleo se reinició para cargar el nuevo mapeo, porque los mapeos se leen al arrancar (A5, 5.4). Entre los dos escenarios hubo una detención externa, de causa no registrada, y el pipeline volvió con los mismos contenedores, así que la comparación se hizo contra el estado posterior a ese reinicio. Frente a ese estado, el núcleo conservó el mismo contenedor y la misma imagen, construida en la base sin MQTT, y entre los servicios existentes, solo el núcleo mostró una nueva hora de arranque. La persistencia y Grafana se reutilizaron sin cambios, y los únicos contenedores nuevos son los tres de MQTT. Después del reinicio, el núcleo cargó los dos mapeos y recibió lecturas de las dos fuentes.

**El tablero no se tocó.** Lee las fuentes, los activos y las variables de las etiquetas del MDC. Con el mismo archivo, el panel de temperatura pasó de mostrar solo los diez equipos Modbus (Figura 11.1) a sumar los diez compresores MQTT, todos en °C (Figura 11.2).

![Figura 11.1](2026-11-27_045859-escenario1-solo-modbus/figura-11-1-informe.png)

*Figura 11.1. Tablero de telemetría en el escenario 1: panel de temperatura con la fuente `modbus-01` sola.*

![Figura 11.2](2026-11-27_123347-escenario2-dos-fuentes/figura-11-2-informe.png)

*Figura 11.2. El mismo tablero en el escenario 2: se suman los compresores de `mqtt-01`, en la misma unidad.*

## 11.4. Trazabilidad de un dato por fuente

Para cada fuente se siguió un dato desde su origen hasta InfluxDB, con la identidad del evento (A5, 5.3: fuente, activo, variable y timestamp) como hilo. Los valores de los puntos se toman de la respuesta cruda de InfluxDB.

**Modbus (escenario 1).** La temperatura del primer equipo:

| Etapa | Lo observado |
|---|---|
| Registro en el simulador | Registro 0 con 65418 (16 bits sin signo), que como entero con signo es -118 |
| Lectura que entra al núcleo | Origen `holding:0`, valor -118, timestamp `1795766863848689407` |
| Mapeo | `equipo-1`, `temperatura`, °C, factor 0,1 |
| Evento en el bus | Identificador `modbus-01:equipo-1:temperatura:1795766863848689407`, valor −11,8 °C |
| Punto en InfluxDB | −11,8 °C en el mismo timestamp |

El registro no trae timestamp: el adaptador lo asigna al leer, y el núcleo completa la identidad. Como el registro 0 valía lo mismo en seis consultas seguidas, la consulta se identificó por la energía del mismo equipo, con un valor único en la captura y el mismo timestamp.

**MQTT (escenario 2).** Se publicó en el broker un payload con valores que el simulador no produce (1,2345 bar y 33,3333 °C) y un timestamp con dígitos por debajo del milisegundo, `2026-11-27T12:37:26.456123457-03:00`.

| Campo del payload | Lectura que entra al núcleo | Evento y punto en InfluxDB |
|---|---|---|
| `presion_bar` 1,2345 | 1.2345 | `presion`, 123.44999999999999 kPa |
| `temperatura_c` 33,3333 | 33.3333 | `temperatura`, 33.3333 °C |
| `en_marcha` verdadero | 1 | `en_marcha`, 1 |

Las tres lecturas, los tres eventos y los tres puntos tienen el mismo timestamp, `1795793846456123457`, y la fuente `mqtt-01`. El 123.44999999999999 es 1,2345 × 100 en el formato de punto flotante del núcleo (A5, 5.3): el punto guarda exactamente el valor del evento.

La temperatura de un compresor MQTT y la de un equipo Modbus llegan a InfluxDB con el mismo nombre canónico (`temperatura`) y la misma unidad (°C), y cada una conserva su fuente y su activo. Es lo que pide uno de los objetivos específicos (Sección III.B): "configurando adaptadores para integrar fuentes de datos heterogéneas y unificar la información en un formato común".

## 11.5. Integridad: porcentaje de mensajes persistidos

El anteproyecto habla de "mensajes correctamente persistidos". La unidad que se cuenta es la del MDC, una identidad por evento: en la corrida de 10 minutos, cada mensaje MQTT del simulador trae tres mediciones y da tres identidades. Una identidad está correctamente persistida si aparece en InfluxDB con la misma unidad, el mismo timestamp y el valor esperado, con una tolerancia mínima porque el núcleo escala con punto flotante.

Lo esperado se arma con el mapeo del repositorio, nunca con el evento que produjo el núcleo, y sale de un punto distinto según la fuente:
- **MQTT:** de lo que publicó la fuente, registrado en el broker. Cubre todo el camino, desde antes del adaptador hasta InfluxDB.
- **Modbus:** de lo que entró al núcleo. En Modbus la identidad nace en el adaptador, que pone el timestamp al leer, y no hay un conjunto anterior que observar por identidades. Por eso el resultado de Modbus cubre desde la entrada del núcleo hasta InfluxDB. Antes de ese punto solo están los contadores del adaptador, que registraron cero lecturas descartadas y cero rechazadas.

**La corrida.** Diez minutos con las dos fuentes en operación normal. Antes de comparar con InfluxDB se cerró la observación: se detuvieron los simuladores, los dos adaptadores informaron que no les quedaba nada por enviar y la persistencia confirmó todo lo que había en el stream de telemetría.

| Fuente | Lo esperado sale de | Identidades persistidas correctamente |
|---|---|---|
| `modbus-01` | La entrada del núcleo | 18.000 de 18.000 |
| `mqtt-01` | El broker (6.000 mensajes) | 18.000 de 18.000 |
| Total | | 36.000 de 36.000 (100 %) |

No hubo identidades faltantes, con otra unidad, con otro valor ni repetidas con valores distintos. Las dos observaciones de MQTT, en el broker y en la entrada del núcleo, solo difieren en los bordes, porque sus capturas empezaron y terminaron con unos dos segundos de diferencia.

## 11.6. Casos controlados

Después de la corrida, con los simuladores detenidos para no mezclarlos con la ventana medida, se publicaron tres payloads conocidos en el broker. La repetición fue una publicación controlada del mismo payload, byte por byte igual a la primera.

| Caso | Lo esperado | Lo observado |
|---|---|---|
| Ejemplo de A5, 5.6, tal cual (sin `temperatura_c`) | Dos puntos en `1794830400250000000`: 125 kPa y 1 | Dos puntos, 125 kPa y 1, uno por identidad |
| El mismo payload, publicado otra vez (simula una reentrega QoS 1) | El núcleo lo recibe y JetStream lo reconoce como duplicado, y los puntos no cambian | Entre ambas publicaciones, el núcleo recibió cuatro lecturas, publicó dos y reconoció dos como duplicadas. Al cierre quedaron dos puntos |
| Timestamp sin zona horaria | El adaptador no envía nada de ese payload y rechaza los tres campos de medición configurados | Nada enviado, y tres rechazos locales con el motivo "timestamp inválido" (el payload trae dos de los tres campos) |

## 11.7. Síntesis

Sumar MQTT no cambió el código del núcleo, de la persistencia ni del tablero, aunque sí la prueba que verifica los mapeos desplegados (Sección V.B). Un dato de cada fuente se siguió de punta a punta, y las dos temperaturas llegan con el mismo nombre canónico y la misma unidad (Secciones VII.B y III.B). En diez minutos se persistieron correctamente 36.000 de 36.000 identidades, con MQTT contado desde el broker y Modbus desde la entrada del núcleo, y los casos controlados cumplieron las reglas de A5 ante un payload repetido o inválido.

Con eso, A11 aporta evidencia sobre una de las dimensiones de la brecha de A1, el MDC. La brecha completa es la combinación de MDC, observabilidad y resiliencia sobre fuentes heterogéneas en el borde, que "no aparece cubierta en los antecedentes revisados". La resiliencia la ensaya A12, y la observabilidad construida en A10 sirve como evidencia en A12 y A13. El ensayo es de una sola corrida por escenario, sobre una base reconstruida, con datos simulados, en una sola estación y en operación normal.
