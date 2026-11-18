# A4. Diseño Conceptual de la Arquitectura y del Pipeline

## 4.1. Alcance de la actividad

Esta actividad define qué hace cada componente del prototipo, cómo se conectan y qué le pasa a un dato desde la fuente hasta el tablero, y fija los límites de recursos que pide el Alcance (Sección VIII.A). Las interacciones se documentan "de forma abstracta" (Sección VII.A): se nombran mecanismos, no parámetros de configuración, que se fijan en la Fase III. Los campos del Modelo de Datos Canónico (MDC) son de A5, y los diagramas formales, de A6.

A1 identificó el MDC como la dimensión que ninguno de los antecedentes revisados cubre plenamente (A1, 2.4). En este diseño, el MDC se materializa en la interfaz entre los adaptadores y el núcleo (4.4): es el único lugar donde cambia el significado de los datos.

## 4.2. Principios de diseño

Los principios salen del anteproyecto:

- **Un adaptador por fuente y una interfaz común:** sumar una fuente no obliga a modificar la lógica de procesamiento existente, "en tanto su semántica sea representable dentro del Modelo de Datos Canónico" (Sección II).
- **Un único punto de transformación:** el procesador central (en adelante, el núcleo) lleva los datos al MDC y recién entonces los pasa a la mensajería (Sección VIII.A).
- **Componentes desacoplados en una sola estación:** la mensajería separa las etapas, y todo corre en contenedores sobre una única estación de trabajo (Sección VIII.A). La Sección VIII.B excluye los despliegues sobre varios nodos.
- **Solo código abierto** (Sección V.D).

El pipeline sigue las seis etapas de la Sección VI: generación, ingesta, transformación, transporte, almacenamiento y consumo.

## 4.3. Componentes y responsabilidades

| Componente | Etapa | Responsabilidad | Tecnología (A3) | Límite de recursos |
|---|---|---|---|---|
| Simulador Modbus TCP | Generación | Expone registros que cambian en el tiempo | Go | No (entorno simulado) |
| Simulador MQTT y Mosquitto | Generación | El simulador publica lecturas en el broker del entorno simulado (A3, 3.7) | Go, Eclipse Mosquitto | No (entorno simulado) |
| Adaptador Modbus | Ingesta | Consulta los registros por *polling*, los decodifica y los entrega al núcleo | Go | Sí |
| Adaptador MQTT | Ingesta | Se suscribe a los topics, decodifica el payload y lo entrega al núcleo | Go | Sí |
| Núcleo | Transformación | Lleva cada lectura al MDC y publica el evento canónico | Go | Sí |
| Mensajería | Transporte | Transporta los eventos y los guarda en disco hasta que se persisten | NATS con JetStream | Sí |
| Módulo de persistencia | Almacenamiento | Escribe los eventos en el repositorio y confirma cada uno después de escribirlo | Go | Sí |
| Repositorio de series temporales | Almacenamiento | Guarda las variables de proceso y las métricas del pipeline | InfluxDB 1.x OSS | Sí |
| Interfaz de observabilidad | Consumo | Los dos tableros del Alcance | Grafana OSS | Propio, informado aparte (4.7) |

El módulo de persistencia también se escribe en Go, por el mismo motivo que A3 dio para el resto de los componentes propios: un único lenguaje (A3, 3.4). Es un componente separado del núcleo porque el Alcance lo presenta como un módulo propio (Sección VIII.A). Los adaptadores van en contenedores propios porque el Alcance los define como "interfaces periféricas independientes" (Sección VIII.A): sumar una fuente no obliga a recompilar el núcleo.

## 4.4. Interfaz adaptador-núcleo y transformación al MDC

Cada adaptador envía sus lecturas al núcleo por HTTP, con el mismo formato para todas las fuentes. Cada lectura lleva, como mínimo, la fuente, la identificación de la variable en el origen (una dirección de registro, o un topic y un campo), el valor decodificado y el timestamp. Los campos exactos se fijan en A5. Este tramo no pasa por la mensajería porque el Alcance la ubica después del procesador central (Sección VIII.A): por el bus no viajan lecturas crudas.

El adaptador se ocupa de la adquisición: sabe qué leer, cómo decodificarlo y le pone a cada lectura la fuente y el timestamp. El núcleo se ocupa de la semántica: asigna el nombre canónico, la unidad y la escala desde un archivo de mapeo por fuente, que es configuración y no código del núcleo.

| | Modbus TCP | MQTT 5.0 |
|---|---|---|
| Quién inicia la lectura | El adaptador consulta (*polling*) [11] | El broker entrega lo que publica el simulador (*pub/sub*) [13] |
| Qué trae el dato | Registros de 16 bits sin nombre ni unidad [11] | La estructura que defina la aplicación. En el simulador, JSON con nombres y unidades propios (A2, 2.3) |
| Qué resuelve el mapeo | Lleva la dirección del registro a una variable canónica, con su escala y su unidad | Lleva el topic y el campo a una variable canónica, con su unidad |
| Quién pone el timestamp | El adaptador, al leer | El simulador, en el payload |

El timestamp se fija una sola vez, lo más cerca posible del origen, y nadie lo cambia después. En MQTT se usa el del payload, porque la calidad de servicio *at least once* admite que un mensaje llegue más de una vez [13] y una copia con otro timestamp sería un dato distinto. Si una fuente MQTT no manda timestamp, lo pone el adaptador al recibir, y se acepta como límite que una reentrega pueda duplicar ese dato.

Una lectura que el núcleo no puede transformar es un rechazo definitivo: el núcleo la descarta, la cuenta como error de procesamiento y se lo informa al adaptador, que no la reenvía. Solo los fallos recuperables (mensajería llena o núcleo con problemas) se responden con error. El adaptador guarda esas lecturas, y las que no reciben respuesta, en un buffer acotado en memoria. Cuando se llena, descarta y cuenta cada descarte.

Para sumar una fuente se agregan su adaptador, su archivo de mapeo y su contenedor en el archivo de Compose. No cambian el código del núcleo, la persistencia ni los tableros, que se construyen sobre las etiquetas canónicas. Las pruebas de integración de A11 lo verifican con el historial de cambios. La extensibilidad semántica del esquema se evalúa en A5 (Sección V.B).

## 4.5. Pipeline de punta a punta

1. **Generación:** el simulador Modbus actualiza sus registros y el simulador MQTT publica una lectura con su timestamp en Mosquitto.
2. **Ingesta:** cada adaptador obtiene la lectura, la decodifica y la envía al núcleo por HTTP.
3. **Transformación:** el núcleo aplica el mapeo de la fuente y produce un evento canónico.
4. **Transporte:** el núcleo publica el evento en la mensajería, que lo guarda en disco.
5. **Almacenamiento:** el módulo de persistencia escribe el evento en InfluxDB y, cuando la escritura terminó bien, lo confirma. Recién entonces la mensajería lo borra.
6. **Consumo:** Grafana consulta InfluxDB.

Las métricas de los componentes propios recorren el mismo camino desde la etapa 4, por un canal aparte (4.8). Diagrama de bloques (el formal es de A6):

```mermaid
flowchart TB
  subgraph sim [Entorno simulado]
    SM[Simulador Modbus]
    SQ[Simulador MQTT] --> MO[Mosquitto]
  end
  subgraph mw [Middleware]
    AM[Adaptador Modbus]
    AQ[Adaptador MQTT]
    N[Núcleo: transformación al MDC]
    J[(NATS JetStream: telemetría y métricas)]
    P[Módulo de persistencia]
    I[(InfluxDB)]
  end
  G[Grafana]
  SM -->|lectura por polling| AM
  MO -->|suscripción| AQ
  AM -->|HTTP| N
  AQ -->|HTTP| N
  N -->|eventos canónicos| J
  J --> P
  P -->|escritura| I
  P -->|confirmación| J
  I --> G
  AM -.->|métricas| J
  AQ -.->|métricas| J
  N -.->|métricas| J
  P -.->|métricas| J
  J -.->|/varz y /jsz| P
```

## 4.6. Comportamiento ante un corte de la base de datos

Los ensayos del Alcance se limitan a "la inyección controlada de fallas lógicas y cortes temporales del servicio de base de datos" (Sección VIII.A). Esta sección describe qué hace el diseño cuando InfluxDB deja de responder. A12 lo prueba.

El módulo de persistencia confirma cada evento solo después de que InfluxDB respondió que la escritura terminó bien. Si no, el evento sigue en la mensajería, que es la única que lo vuelve a entregar, cuando vence una espera de confirmación [17], [38]. Si una reentrega se superpone con una escritura que todavía está en curso, el resultado es el mismo, porque la escritura es idempotente, como se explica más abajo.

El módulo de persistencia pide los eventos cuando está listo para procesarlos [39]. Una base lenta o caída lo frena a él, pero no al núcleo: la diferencia se acumula en la mensajería, que es el mecanismo de contrapresión (*backpressure*) y *buffering* que el Alcance pide aprovechar (Sección VIII.A).

Cada evento se borra apenas se confirma, así que el stream guarda solo lo que todavía no llegó a la base [40]. Es un buffer acotado en disco, no un archivo histórico, que la Sección VIII.B excluye. Se dimensiona para la duración máxima de corte que fije A12.

Cuando el buffer se llena, la mensajería rechaza los eventos nuevos en lugar de borrar los viejos [41]. El núcleo cuenta cada rechazo y le responde con error al adaptador, que usa su buffer en memoria y, si también se llena, descarta y cuenta. Así la contrapresión llega hasta el adaptador sin agregar mecanismos, y cada pérdida queda contada, como pide el Alcance para reducir "el riesgo de pérdida silenciosa de información" (Sección VIII.A).

La confirmación después de escribir asegura que cada evento llegue al menos una vez, no exactamente una vez. Una reentrega no duplica datos: en InfluxDB 1.x un punto se identifica por su medición, sus etiquetas y su timestamp, y un punto que repite los tres se combina con el existente [42]. Como el timestamp se fija una sola vez (4.4), la copia cae sobre el mismo punto.

Cuando la base vuelve, el módulo escribe lo acumulado. A12 mide los tiempos de recuperación y el comportamiento del buffer (Sección VII.B).

## 4.7. Dispositivo de referencia y límites de recursos

La Sección VIII.A pide "límites fijos de asignación de memoria y capacidad de procesamiento en los contenedores del middleware, aproximando restricciones de recursos características de determinados entornos de computación en el borde", sin dar valores. Importan porque las elecciones de A3 dependen de que el footprint sea una restricción real (A3, 3.2 y 3.4). Para que no sean arbitrarios, se toman de un dispositivo de referencia: el Raspberry Pi Compute Module 4 (CM4) de 2 GB.

- **Representativo:** es un módulo pensado para integrarse en otros equipos, y hay computadoras industriales construidas sobre él.
- **Especificaciones oficiales:** cuatro núcleos Cortex-A72 a 1,5 GHz, variantes de 1 a 8 GB, y el fabricante indica que seguirá en producción hasta al menos enero de 2034 [43].
- **Usado en trabajos del área:** trabajos recientes, relevados después de A1, usan Raspberry Pi 4 [44], CM4 [45] y Raspberry Pi 3B+ [46].
- **Restrictivo pero viable:** lo confirma la prueba de viabilidad de esta sección.
- **Versión industrial:** el Kontron AL Pi-Tron CM4 trae 2 GB en su configuración estándar, montaje en riel DIN, 24 V DC y rango de 0 a +55 °C, según la ficha del fabricante [47].

Se elige la variante de 2 GB porque con 1 GB no entra el prototipo completo, tablero incluido, respetando el mínimo de 512 MB que recomienda Grafana [48].

En línea con el "prototipado incremental" de la metodología (Sección VII.A), se hizo una prueba de viabilidad: se corrieron los componentes de terceros con los límites del presupuesto que sigue y una carga sintética de 1000 mensajes por segundo sobre 1000 series (un supuesto propio de la prueba), con una ráfaga de 5000. Se sostuvieron sin quedarse sin memoria y sin errores de escritura, y el buffer rechazó cuando se llenó. Es una prueba de viabilidad, no la evaluación de la Fase IV. Las corridas, las versiones y los resultados están en `docs/design/architecture/technical-test/`.

El presupuesto queda así:

| Contenedor | Base del número | Memoria | CPU |
|---|---|---|---|
| NATS JetStream | Pico nominal medido (110 MiB) más 50 % | 192 MiB | 0,5 |
| InfluxDB 1.x | Pico medido (215 MiB) más 50 % | 352 MiB | 0,5 |
| Adaptador Modbus | Estimación | 32 MiB | 0,25 |
| Adaptador MQTT | Estimación | 32 MiB | 0,25 |
| Núcleo | Estimación | 32 MiB | 0,25 |
| Módulo de persistencia | Estimación | 32 MiB | 0,25 |
| **Middleware** | | **672 MiB** | **2,0** |
| Grafana (aparte) | Mínimo del fabricante [48] | 512 MiB | 1,0 |

Los números salen de abajo hacia arriba, no como una fracción del equipo: para NATS e InfluxDB, el pico medido en la prueba (a carga nominal en NATS, en toda la corrida en InfluxDB) más un margen del 50 %, redondeado hacia arriba a múltiplos de 32 MiB. Los componentes propios son una estimación, porque todavía no existen. La CPU se asigna desde el equipo (2 de sus 4 núcleos), porque lo medido en núcleos x86 no se traslada a un Cortex-A72. Margen, redondeo y reparto de CPU son decisiones propias.

El equipo es el techo: middleware (672 MiB), Grafana (512 MiB) y una reserva propia para el sistema operativo y Docker (512 MiB) suman 1696 de 2048 MiB, y lo que sobra no se usa para aflojar los límites. La comparación entre brokers es la de A3. Lo que A4 agrega es que un límite de este orden restringe de verdad: en la prueba, durante la ráfaga, NATS llegó a su tope con un límite de 128 MiB y quedó cerca del de 192 MiB. Grafana tiene su propio límite y se informa aparte porque el dato se adquiere, se transforma y se persiste sin pasar por él.

Docker limita la memoria y la CPU de cada contenedor [35], pero no emula un procesador ARM ni su frecuencia: los resultados aproximan el comportamiento en el dispositivo, no lo reproducen. Si en A13 algún componente supera su límite, se informa como resultado.

## 4.8. Observabilidad del pipeline

El tablero de salud interna tiene que mostrar "la latencia de ingesta, el estado de actividad de los nodos y las tasas de error de procesamiento" (Sección VIII.A). Las métricas salen de dos lugares, sin Prometheus (A3, 3.6):

- **Mensajería:** NATS expone su estado en `/varz` y `/jsz` [20], y el módulo de persistencia los consulta y los publica como métricas.
- **Componentes propios:** cada adaptador, el núcleo y el módulo de persistencia publican sus contadores (lecturas recibidas, transformadas, rechazadas y descartadas, errores de escritura) y un aviso periódico de actividad.

Las métricas viajan por la mensajería, en un stream propio con su propio límite, para no perder las del período que estudia A12 y sin ocupar el buffer de la telemetría. Los adaptadores las publican directo: la regla de pasar por el núcleo es para la telemetría, y así sus contadores siguen llegando aunque el núcleo se caiga. Los contadores son acumulativos desde el arranque de cada componente, así que el primer aviso después de un corte trae el total aunque se hayan perdido avisos. Si un componente se reinicia, el contador vuelve a cero. Durante un corte, Grafana no muestra datos nuevos porque lee de InfluxDB. Al volver la base, las métricas acumuladas completan el hueco.

**Latencia de ingesta:** se mide desde el timestamp del dato hasta la escritura confirmada en InfluxDB, por fuente. En MQTT incluye el paso por Mosquitto, que está fuera del middleware, y en Modbus empieza en el adaptador. Durante un corte incluye el tiempo en el buffer, que A13 separa de la operación normal. Todos los contenedores comparten el reloj de la estación, una simplificación del laboratorio.

**Estado de los nodos:** la falta de avisos marca a un componente propio como inactivo. El estado de NATS sale de `/varz`, y el de InfluxDB, de las escrituras fallidas.

**Tasas de error:** lecturas que no se pudieron transformar, rechazos de la mensajería, descartes de los adaptadores y escrituras fallidas.

## 4.9. Síntesis y relación con las actividades siguientes

| Decisión de A4 | Continúa en |
|---|---|
| Adaptadores en contenedores propios, conectados al núcleo por HTTP, y mensajería después del núcleo | A6, Fase III (A8, A9) |
| El adaptador se ocupa de la adquisición y el núcleo de la semántica, desde un mapeo por fuente | A5, A11 |
| Timestamp fijado una sola vez | A5, A12 |
| Confirmación después de escribir, buffer en disco que rechaza y cuenta, y contrapresión hasta el adaptador | Fase III (A10), A12 |
| CM4 de 2 GB, middleware de 672 MiB y 2 núcleos, y Grafana aparte | Fase III (A7), A13 |
| Métricas por la mensajería con contadores acumulativos, y latencia por fuente | Fase III (A10), A13 |

## Referencias

[11] Modbus Organization, Inc., "MODBUS Application Protocol Specification V1.1b3," abr. 2012. [En línea]. Disponible en: https://www.modbus.org/file/secure/modbusprotocolspecification.pdf

[13] OASIS, "MQTT Version 5.0. OASIS Standard," 07 mar. 2019. [En línea]. Disponible en: https://docs.oasis-open.org/mqtt/mqtt/v5.0/mqtt-v5.0.html

[17] Synadia / NATS.io, "JetStream," NATS Docs, consultada en oct. 2026. [En línea]. Disponible en: https://docs.nats.io/nats-concepts/jetstream

[20] Synadia / NATS.io, "Server Monitoring," NATS Docs, consultada en oct. 2026. [En línea]. Disponible en: https://docs.nats.io/reference/system/monitor

[35] Docker Inc., "Compose Deploy Specification," Docker Docs, consultada en oct. 2026. [En línea]. Disponible en: https://docs.docker.com/reference/compose-file/deploy/

[38] Synadia / NATS.io, "Ack responses and redelivery," NATS Docs, consultada en nov. 2026. [En línea]. Disponible en: https://docs.nats.io/learn/jetstream/acknowledgment

[39] Synadia / NATS.io, "Consumers," NATS Docs, consultada en nov. 2026. [En línea]. Disponible en: https://docs.nats.io/nats-concepts/jetstream/consumers

[40] Synadia / NATS.io, "Retention policies," NATS Docs, consultada en nov. 2026. [En línea]. Disponible en: https://docs.nats.io/learn/jetstream/retention-policies

[41] Synadia / NATS.io, "Streams," NATS Docs, consultada en nov. 2026. [En línea]. Disponible en: https://docs.nats.io/nats-concepts/jetstream/streams

[42] InfluxData, "Frequently asked questions: How does InfluxDB handle duplicate points?," InfluxDB OSS v1 Documentation, consultada en nov. 2026. [En línea]. Disponible en: https://docs.influxdata.com/influxdb/v1/troubleshooting/frequently-asked-questions/

[43] Raspberry Pi Ltd., "Raspberry Pi Compute Module 4," consultada en nov. 2026. [En línea]. Disponible en: https://www.raspberrypi.com/products/compute-module-4/

[44] J. Rosa-Bilbao, "A Low-Code Containerized Edge Architecture for IIoT Telemetry Orchestration: Mitigating Cloud API Rate Limits Through Dual-Path Routing," Sensors, vol. 26, no. 10, art. 3082, 2026, doi: 10.3390/s26103082.

[45] P. Y. Wong, T. Tran, H. Siswoyo Jo y J. Kua, "A Modular Event-Driven Software Architecture for Open-Source Industrial IoT Edge Gateways," aceptado en IEEE INDIN 2026, arXiv:2610.10544, jul. 2026. [En línea]. Disponible en: https://arxiv.org/abs/2610.10544

[46] K. Habib, M. H. Md Saad, A. Hussain, M. R. Sarker y K. A. Alaghbari, "An Aggregated Data Integration Approach to the Web and Cloud Platforms through a Modular REST-Based OPC UA Middleware," Sensors, vol. 22, no. 5, art. 1952, 2022, doi: 10.3390/s22051952.

[47] Kontron Electronics, "AL Pi-Tron CM4 / AL Pi-Tron CM3," ficha técnica (en alemán), 2024, consultada en nov. 2026. [En línea]. Disponible en: https://www.kontron.com/downloads/datasheets/a/al-pi-tron-cm4_al-pi-tron-cm3-factsheet-kontron-electronics-de.pdf?product=177219

[48] Grafana Labs, "Install Grafana," Grafana Documentation, consultada en nov. 2026. [En línea]. Disponible en: https://grafana.com/docs/grafana/latest/setup-grafana/installation/
