# A4 — Diseño Conceptual de la Arquitectura Lógica y del Pipeline End-to-End

## 4.1. Requisitos y decisiones arquitectónicas

Los requisitos que la arquitectura debe satisfacer no se definen desde cero: se derivan directamente de tres fuentes ya producidas en Fase I.

De la **Descripción del Problema y el Alcance**: (a) coexistencia de fuentes heterogéneas sin ecosistema cerrado por fabricante; (b) toda la arquitectura desplegada en una única estación de trabajo contenerizada, con límites de recursos impuestos por software; (c) recuperación observable ante caída del repositorio de destino, sin pérdida silenciosa de información; (d) separación explícita, en la interfaz de observabilidad, entre variables de proceso y salud interna del pipeline; (e) exclusión expresa de conectividad a la nube, seguridad avanzada y escalabilidad distribuida — la arquitectura no necesita, y por lo tanto no debe, sobre-diseñarse para esos escenarios.

De la **brecha identificada en A1.2**: la arquitectura debe integrar simultáneamente un Modelo de Datos Canónico formal, Observabilidad del Pipeline de primer orden y Resiliencia explícita ante fallos del *sink* — la combinación que ningún antecedente relevado resuelve en conjunto.

Del **stack seleccionado en A3**: los componentes deben ensamblarse respetando el motivo técnico de cada elección — en particular, que NATS/JetStream fue elegido por su footprint mínimo y su mecanismo de persistencia temporal con entrega confirmada por *ack* (del cual emerge el comportamiento de backpressure, ver 4.5), no por sus prestaciones de streaming a gran escala, por lo que el diseño no debe introducir supuestos de clúster distribuido que esa elección justificadamente evita.

## 4.2. Componentes de la arquitectura

| Componente | Responsabilidad |
|---|---|
| Emuladores Modbus TCP y MQTT | Generar de forma continua telemetría simulada con esquemas dispares (A2), representando dos fuentes industriales heterogéneas. |
| Adaptador Modbus | Cliente Modbus TCP que sondea (*polling*) periódicamente al emulador, extrae los registros crudos y los publica en un subject NATS de datos crudos. |
| Ingesta MQTT mediante bridge nativo de NATS | Decisión arquitectónica, no un componente desarrollado: el propio NATS Server recibe conexiones MQTT y traduce cada tópico a un subject NATS equivalente — soporte nativo del núcleo de NATS desde la versión 2.2 [23], independiente de JetStream. JetStream interviene recién si ese tráfico se incorpora a un stream persistente (como ocurre más adelante con el stream canónico, no con este tramo de ingesta crudo). El emulador MQTT se conecta directamente al NATS Server. |
| Procesador Central y Modelo de Datos Canónico | Suscriptor NATS de los subjects de datos crudos (provenientes del Adaptador Modbus y de la ingesta MQTT). Transforma cada esquema de origen al formato canónico y publica el resultado en un subject/stream canónico único. |
| NATS con JetStream | Infraestructura de mensajería: aísla temporal y físicamente a productores de consumidores, persiste el stream canónico y gestiona la entrega garantizada hacia el módulo de persistencia. |
| Módulo de persistencia automatizada | Consumidor *durable* de JetStream sobre el stream canónico. Escribe cada punto en InfluxDB vía Line Protocol [24]. No confirma (*ack*) el mensaje hasta que la escritura se completa con éxito. Adicionalmente, recolecta de forma periódica las métricas nativas expuestas por NATS (`/varz`, `/jsz`) y las propias del pipeline, y las escribe en InfluxDB (ver 4.6) — es el único componente con acceso ya establecido al repositorio de series temporales, por lo que concentrar ahí esta tarea evita introducir un componente adicional solo para ese fin. |
| InfluxDB | Repositorio de series temporales: variables de proceso normalizadas y métricas de salud del pipeline, en *measurements* separados dentro de la misma base. |
| Grafana | Interfaz de observabilidad: dos paneles/dashboards sobre la misma fuente de datos (InfluxDB) — variables de proceso y salud interna del pipeline. |
| Docker / Docker Compose | Orquesta y aísla los componentes anteriores en una red lógica interna, con límites de memoria/CPU por contenedor. |

Cada fuente tiene un mecanismo de ingesta deliberadamente distinto — polling activo para Modbus, *pub/sub* pasivo para MQTT — porque eso es lo que exige representar la heterogeneidad real que motiva el proyecto (A2). Lo único que ambos mecanismos comparten, y lo único que necesitan compartir, es la interfaz de salida hacia el Procesador Central: ambos terminan publicando en un subject NATS de datos crudos, sin que su implementación interna necesite parecerse en nada. Esta separación entre implementación interna e interfaz común es una instancia del patrón *Adapter* [26], aplicado aquí una vez por protocolo en lugar de un único componente que conozca todos los protocolos internamente. Uniformar la implementación de ambos adaptadores no aportaría nada al objetivo del prototipo — al contrario, ocultaría la heterogeneidad que se busca demostrar.

## 4.3. Pipeline end-to-end según el Ciclo de Vida de la Ingeniería de Datos

Siguiendo el marco de Reis y Housley [8] adoptado en la Metodología del proyecto, el pipeline se organiza en las cinco etapas del Ciclo de Vida de la Ingeniería de Datos, con sus *undercurrents* transversales. A nivel de estilo arquitectónico general, esta organización en etapas encadenadas es una instancia de *Pipes and Filters* [27]: cada etapa procesa datos y los entrega a la siguiente sin conocer su implementación interna, lo que permite reemplazar o extender una etapa (p. ej. agregar un tercer protocolo de ingesta) sin modificar las demás. Las cinco etapas:

1. **Generation (Generación):** los emuladores Modbus y MQTT actúan como sistemas de origen, produciendo telemetría con esquemas y semántica propios de cada protocolo (A2).
2. **Ingestion (Ingesta):** el Adaptador Modbus sondea activamente su fuente; la ingesta MQTT vía bridge nativo de NATS recibe de forma pasiva (*push*) — dos mecanismos de ingesta distintos conviviendo en la misma arquitectura, tal como exige el criterio de Heterogeneidad e Ingesta de A1.1.
3. **Transformation (Transformación):** el Procesador Central aplica el Modelo de Datos Canónico, resolviendo la unificación semántica que ningún antecedente de A1.2 cubre de forma nativa.
4. **Storage (Almacenamiento):** ocurre dos veces con propósitos distintos — persistencia de tránsito (JetStream, corta duración, orientada al desacoplamiento y al *buffering*) y persistencia de consulta (InfluxDB, orientada al análisis histórico y la observabilidad).
5. **Serving (Servicio):** Grafana expone los datos almacenados en InfluxDB a los dos casos de uso definidos en el Alcance.

De los *undercurrents*, dos son especialmente relevantes para justificar decisiones ya tomadas: **Data Architecture** (el diseño prioriza acoplamiento débil y reversibilidad de las decisiones de storage, motivo por el cual el bus de mensajería es una capa independiente del repositorio de series temporales) y **Software Engineering** (la elección de Go en A3 responde directamente a este undercurrent). **Security**, como undercurrent, queda deliberadamente sin desarrollo — coherente con la exclusión explícita del Alcance, no por omisión involuntaria.

## 4.4. Interacciones e interfaces

| Origen → Destino | Mecanismo | Formato del dato |
|---|---|---|
| Emulador Modbus → Adaptador Modbus | Modbus TCP, *polling* por función de lectura de registros [11] | Valores crudos sin tipado (registros numéricos) |
| Adaptador Modbus → NATS | Publicación NATS (subject de datos crudos) | Registro de intercambio crudo (A5.2.1), valor aún sin canonizar |
| Emulador MQTT → NATS (bridge nativo) | MQTT v3.1.1/v5, *pub/sub* [13], [23] | Payload JSON arbitrario, estructura propia de la fuente |
| NATS (subjects crudos) → Procesador Central | Suscripción NATS | Registro de intercambio crudo (Modbus) / payload MQTT traducido sin envolver (MQTT) |
| Procesador Central → NATS (JetStream) | Publicación en stream canónico persistente | Modelo de Datos Canónico |
| NATS (JetStream) → Módulo de persistencia | Consumidor *durable*, con *ack* explícito | Modelo de Datos Canónico |
| Módulo de persistencia → InfluxDB | HTTP API, Line Protocol [24] | Puntos de serie temporal (*measurement*, *tags*, *fields*, timestamp) |
| InfluxDB → Grafana | *Data source* nativo InfluxDB | Consultas Flux/InfluxQL |

Un punto de diseño que vale explicitar: el bridge MQTT nativo de NATS resuelve el transporte del segundo protocolo sin necesidad de un componente adaptador propio — pero **no** resuelve la unificación semántica. El payload que llega al Procesador Central sigue siendo la estructura JSON arbitraria que definió el emulador; el Modelo de Datos Canónico sigue siendo indispensable exactamente en el mismo punto que si hubiera llegado por un adaptador programado a mano. Esto refuerza, con un ejemplo concreto de la propia arquitectura, el argumento central de A1.2: transporte y unificación semántica son problemas distintos, y ninguna solución de transporte —por más elegante que sea— resuelve el segundo por sí sola.

Un segundo punto, ligado al anterior: el registro de intercambio crudo de A5.2.1 se define como el contrato de entrada del Procesador Central, pero solo el Adaptador Modbus lo construye como paso explícito antes de publicar a NATS. Para MQTT, al no existir adaptador propio, es el propio Procesador Central quien construye ese mismo registro (asignando `source_id`, `protocol_origin` e `ingestion_timestamp`) inmediatamente al recibir el payload traducido por el bridge, antes de aplicar la regla de transformación de A5.4. El contrato es común a nivel semántico — ambos caminos terminan produciendo el mismo registro antes de canonizar — aunque el componente que lo construye difiere según el protocolo.

## 4.5. Resiliencia y desacoplamiento

El *buffering* exigido por el Alcance ocurre en el stream JetStream que conecta al Procesador Central con el Módulo de persistencia. El mecanismo instancia dos patrones de integración ya catalogados por Hohpe y Woolf [6]: un *Publish-Subscribe Channel* para el desacoplamiento entre productor y consumidor, y *Guaranteed Delivery* para no perder mensajes mientras el consumidor está inactivo o degradado. El mecanismo es el siguiente: JetStream provee persistencia temporal del stream y control de entrega mediante confirmaciones (*ack*) — no reintenta ni descarta por sí mismo, sino que retiene cada mensaje hasta que el consumidor lo confirma, permitiendo que este último procese a su propio ritmo. El Módulo de persistencia es un consumidor *durable* que solo confirma un mensaje cuando la escritura en InfluxDB se completó con éxito; ante un fallo de escritura, el módulo captura el error y no confirma el mensaje, y es JetStream —según la política de reintrega configurada para el consumidor (tiempo de espera de *ack* y cantidad máxima de reintregas)— quien lo redelivera más adelante, sin que el módulo deba implementar su propia lógica de reintento o sondeo. El comportamiento de *backpressure* propiamente dicho no es una propiedad aislada de JetStream, sino que emerge de la relación entre productor, stream y consumidor, gobernada por las políticas de retención y capacidad configuradas para ese stream. Al restablecerse la conectividad, el consumidor reanuda desde el primer mensaje no confirmado, sin pérdida **mientras esos mensajes permanezcan dentro de la política de retención y capacidad configuradas** — si el stream alcanza su límite de tamaño o tiempo antes de que InfluxDB se recupere, los mensajes más antiguos pueden descartarse según la política definida; no es una garantía de pérdida cero incondicional, sino acotada por esa configuración.

Este mecanismo materializa directamente el punto del Alcance sobre backpressure y buffering local, y es la respuesta concreta a la ausencia que A1.2 documentó como no resuelta en el antecedente de Dellisanti (buffering ante caída del canal hacia el *sink*).

El desacoplamiento temporal y físico entre Procesador Central y Módulo de persistencia —el criterio EDA de A1.1— queda satisfecho por el mismo mecanismo: ninguno de los dos componentes necesita conocer la disponibilidad del otro en tiempo real.

## 4.6. Observabilidad

Siguiendo la separación de casos de uso definida en el Alcance, y el principio de tratar la observabilidad como propiedad instrumentada del sistema — no como un derivado incidental de los datos de negocio — desarrollado por Majors, Fong-Jones y Miranda [10], se instrumentan dos categorías de datos hacia el mismo repositorio (InfluxDB), evitando introducir un segundo *stack* de monitoreo (p. ej. Prometheus) que el Alcance no contempla y que no se justifica en un prototipo de una sola estación de trabajo:

- **Variables de proceso:** el flujo normal de telemetría canónica, ya cubierto por el pipeline descripto en 4.3-4.4.
- **Salud interna del pipeline:** cada componente propio (Adaptador Modbus, Procesador Central, Módulo de persistencia) instrumenta y escribe periódicamente a InfluxDB, en un *measurement* separado, sus propias métricas — latencia de procesamiento, tasa de error, timestamp de último mensaje procesado. A esto se suma la información que NATS ya expone de forma nativa en sus endpoints de monitoreo (`/varz`, `/jsz`) [16], [23] — longitud de los streams, estado de los consumidores, mensajes pendientes de *ack* — que el Módulo de persistencia recolecta periódicamente y vuelca a InfluxDB (4.2), sin requerir un exportador de terceros.

Ambas categorías conviven en la misma base de datos y se visualizan en Grafana como paneles separados, satisfaciendo los dos casos de uso del Alcance sin duplicar infraestructura. Vale una precisión: al escribirse en InfluxDB, esta observabilidad es operacional durante la ejecución normal del sistema y para registrar el proceso de recuperación una vez restablecido el servicio — si InfluxDB es el componente que está caído, las métricas de salud del pipeline generadas durante esa ventana tampoco pueden persistirse en el momento (quedan retenidas en JetStream junto con la telemetría de proceso, sujeto a la misma política de retención de 4.5). No es una limitación del diseño en sí, pero conviene no presentarlo como una garantía de observabilidad absoluta e ininterrumpida durante una caída total del propio *sink*.

## 4.7. Síntesis de la arquitectura propuesta

El pipeline resultante conecta dos fuentes heterogéneas (Modbus por *polling*, MQTT por *pub/sub* nativo en NATS) a un Procesador Central que impone un Modelo de Datos Canónico único, publica el resultado en un stream NATS/JetStream que actúa simultáneamente como mecanismo de desacoplamiento y de *buffering* ante fallos del destino, persiste en InfluxDB, y expone tanto las variables de proceso como la salud del propio pipeline en un único tablero Grafana. Cada decisión de este diseño remite a una fuente concreta: el Alcance fija las restricciones no negociables, A1.2 fija qué combinación de capacidades debe resolverse de forma conjunta y no fragmentada, A2 fija el comportamiento de los dos protocolos a integrar, y A3 fija con qué tecnologías se construye cada pieza. La integración de estas cuatro fuentes en una arquitectura única y coherente es el aporte propio de esta actividad.

Los diagramas de flujo de datos y de despliegue que documentan formalmente esta arquitectura —incluyendo la disposición de componentes en contenedores y la red lógica interna— se desarrollan en A6, conforme a lo previsto en la Metodología (Fase II).

## Referencias

[6] G. Hohpe y B. Woolf, *Enterprise Integration Patterns: Designing, Building, and Deploying Messaging Solutions*. Boston, MA: Addison-Wesley, 2003.

[8] J. Reis y M. Housley, *Fundamentals of Data Engineering: Plan and Build Robust Data Systems*. Sebastopol, CA: O'Reilly Media, 2022.

[10] C. Majors, L. Fong-Jones y G. Miranda, *Observability Engineering: Achieving Production-Ready Modern Systems*. Sebastopol, CA: O'Reilly Media, 2022.

[11] Modbus Organization, Inc., "MODBUS Application Protocol Specification V1.1b3," Apr. 2012. [En línea]. Disponible en: https://www.modbus.org/file/secure/modbusprotocolspecification.pdf

[13] OASIS, "MQTT Version 5.0. OASIS Standard," 07 mar. 2019. [En línea]. Disponible en: https://docs.oasis-open.org/mqtt/mqtt/v5.0/os/mqtt-v5.0-os.html

[16] Synadia, "NATS and Kafka Compared," 2024. [En línea]. Disponible en: https://www.synadia.com/blog/nats-and-kafka-compared

[23] NATS Docs, "MQTT," actualizado 2026. [En línea]. Disponible en: https://docs.nats.io/learn/mqtt/ ; NATS Server, "README-MQTT.md." [En línea]. Disponible en: https://github.com/nats-io/nats-server/blob/main/server/README-MQTT.md

[24] InfluxData, "Line Protocol," InfluxDB OSS v2 Documentation. [En línea]. Disponible en: https://docs.influxdata.com/influxdb/v2/reference/syntax/line-protocol/

[26] E. Gamma, R. Helm, R. Johnson y J. Vlissides, *Design Patterns: Elements of Reusable Object-Oriented Software*. Boston, MA: Addison-Wesley, 1994.

[27] D. Garlan y M. Shaw, "An Introduction to Software Architecture," Carnegie Mellon University, School of Computer Science, Technical Report CMU-CS-94-166, ene. 1994.