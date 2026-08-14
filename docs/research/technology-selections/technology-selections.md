# A3 — Evaluación Comparativa y Selección del Stack Tecnológico Final

## 3.1. Metodología de selección

Siguiendo el Enfoque Metodológico General (técnicas de benchmarking sobre rendimiento, madurez e interoperabilidad), se aplica una matriz de ponderación por categoría tecnológica. Para cada categoría se definen criterios de evaluación con un peso relativo (que suma 1,00), cada candidato se puntúa de 1 a 5 por criterio, y se selecciona el de mayor puntaje ponderado. Los pesos se derivan directamente de las restricciones del Alcance del Trabajo — en particular, la restricción de recursos en el borde y la necesidad de backpressure/buffering explícita en el Módulo de persistencia automatizada — y no de preferencias genéricas de mercado. Las puntuaciones representan una valoración ordinal basada en la evidencia presentada en la bibliografía y se utilizan únicamente para operacionalizar la comparación, no como una medición cuantitativa exacta.

Se aplica matriz completa a las tres decisiones con múltiples candidatos viables y criterios en tensión real (mensajería, series temporales, lenguaje del núcleo). La contenerización y el tablero de observabilidad se resuelven por justificación directa, dado que el propio Alcance y la evidencia ya reunida en A1.2 dejan un candidato claramente dominante en ambos casos.

**Relación con los criterios de A1.1:** los criterios de estas matrices particularizan, para la evaluación de tecnologías concretas, algunos de los seis criterios definidos en A1.1 para evaluar antecedentes completos: Footprint de recursos corresponde a Adecuación a Edge Computing; Backpressure/QoS corresponde a Resiliencia y Persistencia Local; Observabilidad nativa corresponde a Observabilidad del Pipeline. Madurez, Latencia, Licencia y Velocidad de desarrollo son criterios operativos propios de una decisión de selección tecnológica, sin equivalente directo en A1.1 — se incorporan porque A1.1 fue diseñado para comparar soluciones completas, no piezas de infraestructura aisladas.

**Criterio de acotación de candidatos:** en cada categoría se comparan las 2-3 opciones más establecidas y citadas en la literatura técnica actual para ese tipo de componente — no un relevamiento exhaustivo del mercado. Alternativas adicionales existen en todas las categorías (por ejemplo Redpanda o Apache Pulsar en mensajería, Rust como lenguaje de implementación); se excluyeron por no aportar un eje de comparación distinto de los ya cubiertos por la terna elegida, priorizando así el plazo de entrega del proyecto.

**Origen de los datos comparativos:** los benchmarks citados en esta sección son de terceros y de propósito general (HTTP sintético, mensajería genérica, series temporales genéricas), publicados en blogs técnicos independientes y no en literatura revisada por pares ni documentación oficial de los proyectos — ninguno se ejecutó sobre este proyecto en particular ni sobre su patrón de uso específico. Se usan como evidencia razonable, no concluyente, para fundamentar la selección en esta etapa de diseño; la Fase IV (validación experimental) es la instancia prevista para confirmar estos supuestos con mediciones propias sobre el prototipo real.

---

## 3.2. Infraestructura de mensajería y transporte de eventos

### Candidatos evaluados

Se comparan estas tres por ser las opciones de mensajería orientada a eventos más establecidas para este tipo de arquitectura, cada una representando un enfoque de diseño distinto (log durable, mensajería en memoria, y AMQP tradicional):

- **Apache Kafka:** plataforma de streaming distribuido basada en un log de eventos durable y particionado, con replay y semánticas de entrega configurables [16].
- **NATS (con JetStream):** sistema de mensajería ligero, escrito en Go, con un núcleo pub/sub en memoria (Core NATS) y una capa opcional de persistencia con QoS configurable (JetStream) [16].
- **RabbitMQ:** *broker* AMQP maduro, con enrutamiento flexible (exchanges directos, de tópico, fanout) y control de flujo basado en créditos [17].

### Matriz de ponderación

| Criterio | Peso | Kafka | NATS (JetStream) | RabbitMQ |
|---|---|---|---|---|
| Footprint de recursos (memoria/CPU) | 0,30 | 2 | 5 | 3 |
| Backpressure/QoS ante degradación del sink | 0,25 | 5 | 4 | 4 |
| Madurez y ecosistema | 0,15 | 5 | 3 | 5 |
| Latencia/rendimiento | 0,15 | 3 | 5 | 2 |
| Observabilidad nativa (métricas expuestas) | 0,15 | 3 | 5 | 4 |
| **Total ponderado** | | **3,50** | **4,45** | **3,55** |

### Justificación de los puntajes

Según un benchmark independiente no institucional [16], un nodo NATS con JetStream arranca en frío consumiendo del orden de 6 MiB de RAM, frente a ~327 MiB de Kafka en la misma condición — más de un orden de magnitud de diferencia; el mismo benchmark reporta latencias de NATS por debajo del milisegundo (todo en memoria), frente a un rango de 5-20 ms para Kafka al escribir a disco. Ese benchmark mide específicamente un patrón de solicitud-respuesta; el proyecto opera bajo un patrón de publicación unidireccional (productor → stream → consumidor), por lo que la cifra se toma como indicio razonable de las diferencias de footprint y arquitectura entre las tres opciones, no como una medición directa del patrón de uso real del proyecto — ese patrón se mide recién en Fase IV. En observabilidad, la evidencia consultada corrige una intuición común: NATS embebe el monitoreo directamente en el proceso del servidor (endpoints JSON nativos en `/varz`, `/jsz`), sin depender de una JVM instrumentada como sí requiere Kafka vía JMX [22]. Esto no significa que la observabilidad esté resuelta sin ningún componente adicional — igualmente se necesita un mecanismo que recolecte esos endpoints y los transforme al formato del repositorio elegido (ver 3.6) —, pero sí que NATS parte de una base más liviana y sin la sobrecarga de instrumentar una JVM que exige Kafka. Kafka sigue siendo superior en madurez y en garantías de durabilidad a gran escala, pero esas fortalezas apuntan a clústeres distribuidos de múltiples nodos — un escenario que el propio Alcance descarta (una sola estación de trabajo). RabbitMQ es maduro y expone su propia UI de administración con métricas nativas (por eso puntúa cerca de NATS en este criterio), pero no aporta ninguna ventaja concreta sobre NATS para este caso, y mostró la mayor latencia de los tres en el escenario medido por la fuente consultada [16].

**En una frase (para la defensa): no se descarta Kafka por ser malo, sino porque está diseñado para un problema distinto — clústeres distribuidos de gran escala — y su costo de recursos no resulta adecuado para un prototipo de una sola estación de trabajo con restricciones de borde.**

### Selección: NATS con JetStream

Resulta la opción que mejor se ajusta a la restricción de hardware en el borde declarada en el Alcance. JetStream ofrece las garantías concretas que exige el Módulo de persistencia automatizada del Alcance — persistencia del stream, niveles de entrega configurables (*at-most-once* y *at-least-once*) y confirmación explícita por *ack* —, sin resignar tampoco la observabilidad básica discutida arriba.

---

## 3.3. Repositorio de series temporales

### Candidatos evaluados

- **InfluxDB:** motor de base de datos de series temporales de propósito específico, con protocolo de ingesta por líneas (*Line Protocol*) [18].
- **TimescaleDB:** extensión de PostgreSQL que particiona automáticamente los datos por tiempo (*hypertables*) [18], [19].

### Matriz de ponderación

| Criterio | Peso | InfluxDB | TimescaleDB |
|---|---|---|---|
| Footprint de recursos | 0,25 | 4 | 3 |
| Integración nativa con Grafana OSS (sin plugins de pago) | 0,20 | 5 | 5 |
| Rendimiento a la cardinalidad esperada (A2) | 0,20 | 5 | 3 |
| Madurez y ecosistema | 0,15 | 4 | 5 |
| Licencia (funcionalidad completa sin restricciones) | 0,20 | 4 | 3 |
| **Total ponderado** | | **4,40** | **3,70** |

### Justificación de los puntajes

El criterio de cardinalidad y el de footprint son los más determinantes para este prototipo, y concentran juntos el mayor peso de la matriz (0,45): un benchmark comparativo muestra que InfluxDB rinde mejor específicamente en escenarios de baja cardinalidad (pocos dispositivos emitiendo datos), mientras que la ventaja de TimescaleDB (hasta 3,5x superior) aparece recién en escenarios de alta cardinalidad [19] — situación inversa a la esperada para el prototipo, que según A2 operará con un número reducido de variables por fuente. El criterio de licencia se mantiene como factor adicional: TimescaleDB distribuye su núcleo bajo Apache 2.0 (la edición ofrecida sin modificaciones por proveedores cloud como Microsoft o DigitalOcean), mientras que funcionalidades centrales para un pipeline de telemetría — compresión, agregados continuos y políticas de retención automatizadas — están bajo la Timescale License (TSL), una licencia *source-available* que permite el uso gratuito en modalidad autoalojada pero no está reconocida como open-source por la OSI, según la documentación oficial y los términos de licencia publicados por el proyecto [25]. InfluxDB, en su edición OSS, no presenta esa fragmentación de licencia para las funciones básicas de ingesta y consulta requeridas por el prototipo.

Vale un señalamiento adicional que conecta con A1.2: en el antecedente de Dellisanti, el uso de MongoDB obligó a un rodeo técnico (plugin *Infinity* + conexión indirecta vía API REST) porque el conector nativo de Grafana para MongoDB solo está disponible en la licencia Enterprise, de pago. InfluxDB y TimescaleDB evitan ese problema por completo: ambos cuentan con *data source* nativo y gratuito en Grafana OSS.

### Selección: InfluxDB

Según la matriz aplicada, InfluxDB resulta la opción con mejor ajuste a la cardinalidad esperada del prototipo, footprint más liviano y sin fragmentación de licencia en las funciones que el proyecto necesita.

---

## 3.4. Lenguaje y runtime para el Procesador Central y los Adaptadores de Ingesta

### Candidatos evaluados

Go, Python y Node.js — los tres cuentan con bibliotecas cliente maduras para Kafka/NATS, MQTT y Modbus, por lo que la decisión se resuelve por las restricciones de recursos y el paradigma de concurrencia, no por disponibilidad de librerías. Esta comparación aplica tanto al Procesador Central y los Adaptadores de Ingesta como al Módulo de simulación de dispositivos industriales (Modbus/MQTT): al ser todos componentes del mismo prototipo, conviene resolverlos con un único lenguaje para evitar duplicar tooling de build, testing y contenerización sin una razón técnica que lo justifique.

### Matriz de ponderación

| Criterio | Peso | Go | Python | Node.js |
|---|---|---|---|---|
| Footprint de recursos (memoria en reposo) | 0,30 | 5 | 2 | 3 |
| Rendimiento en I/O concurrente | 0,25 | 5 | 3 | 4 |
| Madurez del ecosistema cliente (mensajería/IoT) | 0,20 | 4 | 5 | 5 |
| Velocidad de desarrollo dado el plazo de entrega | 0,25 | 3 | 5 | 4 |
| **Total ponderado** | | **4,30** | **3,60** | **3,90** |

### Justificación de los puntajes

Según un benchmark independiente de footprint bajo restricción extrema de memoria (contenedores limitados a 1 GB) [20], Go se destacó por su gestión de memoria predecible bajo presión, frente a un comportamiento notablemente menos eficiente de Python en el mismo escenario; en un benchmark independiente de throughput HTTP [21], Go superó a Node.js y especialmente a Python tanto en velocidad de respuesta como en uso pico de memoria. Node.js, pese a su buen desempeño en I/O concurrente vía *event loop*, comparte un riesgo estructural con el identificado en A1.2 para Node-RED, acotado a un escenario específico: si el procesamiento de una transformación resulta CPU-bound o prolongado, bloquea el único hilo del *event loop* y puede introducir latencia menos predecible en la ingesta de otras fuentes concurrentes mientras dura ese bloqueo — no es una desventaja general de Node.js para I/O concurrente, sino un riesgo puntual bajo ese tipo de carga. No hay evidencia experimental propia de que esto ocurra en este proyecto en particular; es una consideración de diseño a tener en cuenta. Python ofrece la mayor velocidad de desarrollo (relevante dado el plazo de entrega de unos meses) pero paga el costo más alto en footprint, el criterio de mayor peso dado el Alcance.

Un dato adicional que refuerza la coherencia de la elección: eKuiper — identificado en A1.2 como el antecedente más sólido en resiliencia y observabilidad — está escrito en Go, lo cual es indicio adicional (no prueba concluyente) de que el lenguaje resulta adecuado para el tipo de motor de streaming ligero que este prototipo busca construir.

### Selección: Go

Según la matriz aplicada, Go resulta la opción con mejor footprint y rendimiento en I/O concurrente, con ecosistema suficientemente maduro (clientes disponibles para NATS, MQTT y Modbus) para no comprometer el plazo de entrega pese a una curva de aprendizaje algo mayor que Python.

Para el Módulo de simulación no resulta necesario implementar los protocolos desde cero: existen bibliotecas Go de código abierto que ya resuelven la capa de protocolo tanto para MQTT (rol cliente/publicador) como para Modbus TCP (rol servidor/esclavo), dejando como trabajo propio solo la lógica de generación de telemetría simulada. La selección de la biblioteca concreta para cada protocolo es una decisión de implementación que se resuelve en Fase III.

---

## 3.5. Contenerización

Se selecciona **Docker / Docker Compose** sin matriz de ponderación completa: es la tecnología de contenerización confirmada en tres de los cuatro antecedentes relevados en A1.2 (Node-RED, eKuiper y la infraestructura de Dellisanti; para Su & Zhang no se relevó evidencia al respecto, dado que solo se accedió a resumen e introducción), y es además el entorno de despliegue estándar de facto documentado por NATS e InfluxDB, lo que reduce el riesgo de integración. Adicionalmente, Docker permite fijar límites de memoria y CPU por contenedor (`--memory`, `--cpus`) de forma directa, mecanismo requerido explícitamente por el punto de Restricción de hardware en el borde del Alcance. Podman es la alternativa más consolidada, pero no ofrece ventaja concreta para este caso de uso y añadiría una variable de riesgo no justificada dado el plazo del proyecto.

## 3.6. Interfaz de observabilidad y analítica

Se selecciona **Grafana (OSS, autoalojado)** sin matriz de ponderación completa: ya fue validado como antecedente funcional en Dellisanti (A1.2) y cuenta con *data source* nativo y gratuito para InfluxDB (elegido en 3.3). El ecosistema de NATS ofrece un camino de integración con Grafana vía Prometheus (con el que Grafana también integra de forma nativa), a través del exportador oficial de NATS citado en 3.2 [22]; sin embargo, el diseño de A4 no utiliza ese exportador ni introduce Prometheus como *stack* adicional. En su lugar, el Módulo de Persistencia consulta directamente los endpoints de monitoreo nativos de NATS (`/varz`, `/jsz`, que devuelven JSON sobre HTTP) y escribe esas métricas en InfluxDB junto con la telemetría de proceso (A4.2, A4.6) — un mecanismo más simple que evita duplicar infraestructura de monitoreo en un prototipo de una sola estación de trabajo. De todos modos, se evita la fricción de licenciamiento que el propio antecedente de Dellisanti documentó al intentar conectar una base NoSQL no soportada nativamente.

---

## 3.7. Stack tecnológico final consolidado

| Componente de la arquitectura | Tecnología seleccionada |
|---|---|
| Infraestructura de mensajería y transporte de eventos | NATS (JetStream) |
| Repositorio de series temporales | InfluxDB |
| Lenguaje/runtime — Procesador Central y Adaptadores | Go |
| Contenerización | Docker / Docker Compose |
| Interfaz de observabilidad y analítica | Grafana (OSS) |

## Referencias

[16] Synadia, "NATS and Kafka Compared," 2024. [En línea]. Disponible en: https://www.synadia.com/blog/nats-and-kafka-compared; benchmark de footprint y latencia: "Message Broker Throughput: RabbitMQ vs Kafka vs NATS." [En línea]. Disponible en: https://petrolmuffin.github.io/BrokersPerformance/

[17] Comparativa de arquitectura y control de flujo AMQP: "NATS vs RabbitMQ vs Kafka: Choosing the Right Message Broker for Go," TechLife, 2025. [En línea]. Disponible en: https://techlife.blog/posts/go-messaging-systems/

[18] Basekick Labs, "5 InfluxDB Alternatives in 2026: An Honest Comparison," 2026. [En línea]. Disponible en: https://basekick.net/blog/influxdb-alternatives-2026

[19] Tiger Data (Timescale), "TimescaleDB vs. InfluxDB," actualizado 2023/2026. [En línea]. Disponible en: https://www.tigerdata.com/blog/timescaledb-vs-influxdb-for-time-series-data-timescale-influx-sql-nosql-36489299877

[20] Mandeep, "1GB Memory Limit Challenge: Go vs Rust vs Python vs Java," Medium, ago. 2025. [En línea]. Disponible en: https://medium.com/@mandeepmonty2906/1gb-memory-limit-challenge-go-vs-rust-vs-python-vs-java-survival-results-will-shock-you-4c3f81fb496c

[21] WWT, "Performance Benchmarking: Bun vs. C# vs. Go vs. Node.js vs. Python," 2026. [En línea]. Disponible en: https://www.wwt.com/blog/performance-benchmarking-bun-vs-c-vs-go-vs-nodejs-vs-python

[22] T. Derzhavets, "NATS JetStream vs Kafka: Choosing the Right Persistent Messaging Layer for Cloud-Native Systems," feb. 2026. [En línea]. Disponible en: https://timderzhavets.com/blog/nats-jetstream-vs-kafka-choosing-the-right-persistent/; Synadia, "Beyond Streaming Log Processing — NATS JetStream vs Apache Kafka." [En línea]. Disponible en: https://www.synadia.com/resources/beyond-streaming

[25] Tiger Data, "Software Licensing: Timescale License (TSL)," Legal / Licenses. [En línea]. Disponible en: https://www.tigerdata.com/legal/licenses