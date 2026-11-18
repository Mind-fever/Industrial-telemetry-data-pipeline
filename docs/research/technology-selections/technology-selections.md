# A3. Evaluación Comparativa y Selección del Stack Tecnológico Final

## 3.1. Metodología de selección

Para las tres decisiones con varios candidatos viables y criterios en tensión (mensajería, series temporales y lenguaje) se usa una matriz de ponderación: cada criterio tiene un peso, los pesos suman 1,00, cada candidato recibe de 1 a 5 por criterio y se elige el de mayor total. Si dos candidatos empatan, decide el criterio de mayor peso que los distinga. La contenerización y la interfaz de observabilidad se resuelven sin matriz, porque una alternativa cumple directamente lo que pide el Alcance y las demás no aportan una ventaja equivalente.

**Pesos:** el footprint de recursos en el borde y la contrapresión ante la caída del destino reciben los pesos más altos, porque son restricciones explícitas del Alcance (Sección VIII.A); los atributos deseables pero no exigidos (madurez, velocidad de desarrollo) reciben los más bajos. La excepción es la velocidad de desarrollo en la matriz de lenguaje, que pesa 0,25 porque el plazo lo fija el cronograma del anteproyecto (Sección IX, 25 semanas); esa decisión favorece a Python, no al lenguaje elegido. La licencia queda en un punto intermedio porque responde a un compromiso del anteproyecto: usar solo herramientas de código abierto (Sección V.D).

**Escala:** 1 = muy desfavorable, 2 = desfavorable, 3 = adecuado, 4 = favorable y 5 = muy favorable, siempre comparando a los candidatos entre sí. Si la evidencia no permite distinguir a dos candidatos en un criterio, reciben el mismo puntaje.

**Valoraciones propias:** la madurez del ecosistema y la velocidad de desarrollo no tienen una fuente que las mida de forma comparable, así que sus puntajes son una valoración propia. Se comprobó que igualar esos puntajes entre los candidatos no cambia ninguna de las tres selecciones.

**Relación con A1.1:** tres criterios bajan a tecnologías concretas los de A1.1: el footprint (Adecuación a Edge Computing), la contrapresión y la calidad de servicio (Resiliencia y Persistencia Local) y la observabilidad nativa (Observabilidad del Pipeline). Los demás son propios de una selección tecnológica.

**Candidatos y fuentes:** en cada categoría se comparan dos o tres alternativas viables que representan enfoques distintos; no es un relevamiento exhaustivo. Los benchmarks citados son de terceros, de propósito general y no revisados por pares, y cuando una fuente pertenece a una empresa interesada en el resultado se indica. El benchmarking que el anteproyecto prevé para esta actividad (Sección VII.B) se hace comparando estos benchmarks publicados, no con pruebas propias de cada candidato. Por eso se usan como evidencia orientativa: la Fase IV mide solo el stack elegido, para comprobar que cumple las restricciones del Alcance.

## 3.2. Mensajería y transporte de eventos

### Candidatos

Representan tres enfoques distintos: un log durable, mensajería con persistencia opcional y un broker AMQP.

- **Apache Kafka:** plataforma de streaming basada en un log de eventos durable y particionado; los eventos no se borran al consumirlos y pueden leerse de nuevo [16].
- **NATS con JetStream:** mensajería con un núcleo *pub/sub* sin persistencia, que entrega solo a los suscriptores conectados, y una capa de persistencia opcional, JetStream [17].
- **RabbitMQ:** broker AMQP basado en colas [18].

### Matriz de ponderación

| Criterio | Peso | Kafka | NATS (JetStream) | RabbitMQ |
|---|---|---|---|---|
| Footprint de recursos en reposo (memoria) | 0,30 | 2 | 5 | 3 |
| Contrapresión y QoS ante caída del destino | 0,25 | 4 | 4 | 4 |
| Madurez y ecosistema | 0,15 | 5 | 3 | 5 |
| Latencia y rendimiento | 0,15 | 1 | 5 | 4 |
| Observabilidad nativa | 0,15 | 3 | 5 | 5 |
| **Total ponderado** | | **2,95** | **4,45** | **4,00** |

### Justificación

**Footprint:** en un benchmark independiente con los tres brokers en Docker y configuración por defecto, la memoria en reposo fue de 6 MiB para NATS con JetStream, 122 MiB para RabbitMQ y 327 MiB para Kafka [19]. Es memoria al arranque; el consumo de NATS bajo la carga del prototipo se mide en la Fase IV. El mismo benchmark informa memoria bajo carga, pero de los clientes de la prueba y no de los brokers, así que ese dato no se usa.

**Contrapresión y QoS:** si el consumidor confirma cada mensaje (o avanza su posición, en Kafka) recién después de escribirlo en la base, los tres conservan los que el destino todavía no procesó, con mecanismos distintos: en Kafka cada consumidor lleva su posición (*offset*) en un log que se conserva aunque ya se haya leído [16], en JetStream cada mensaje se confirma y se reentrega si no llega la confirmación [17], y RabbitMQ los mantiene en la cola hasta recibir la confirmación del consumidor [18]. Kafka está pensado además para retener datos durante mucho tiempo y trae APIs para conectores (Kafka Connect) y procesamiento de streams (Kafka Streams) [16], pero el Alcance solo prueba cortes temporales de la base de datos (Sección VIII.A) y no usa esas integraciones. Para esos cortes, ninguno cubre el caso mejor que los otros, así que reciben el mismo 4.

**Latencia:** en el patrón productor-consumidor asíncrono del mismo benchmark, el más cercano al de este proyecto, Kafka tardó entre 32,5 y 39 veces más que NATS en completar los lotes de mensajes de hasta 4 KB (tiempo de finalización P95 de cada lote), y RabbitMQ entre 1,6 y 1,8 veces más, aunque completó antes los lotes con mensajes de 64 KB o más [19]. El autor aclara que un Kafka de un solo nodo y una sola partición es su peor escenario, pero es justamente el que impone el Alcance, que excluye los despliegues sobre varios nodos (Sección VIII.B).

**Observabilidad:** NATS expone las métricas del servidor en JSON por HTTP (`/varz`, `/jsz`) al configurar un puerto de monitoreo [20]. RabbitMQ muestra métricas en su interfaz de administración y trae incluido un plugin que las expone por HTTP en formato Prometheus, que se activa por configuración [21]. En los dos casos alcanza con configurar el broker, así que reciben el mismo 5. Kafka las expone por JMX, lo que requiere un mecanismo adicional para recolectarlas [22].

### Selección: NATS con JetStream

NATS obtiene el mejor total por su footprint y su latencia, y JetStream cubre lo que exige el Módulo de persistencia automatizada: persistencia del stream, entrega confirmada por *ack* y métricas propias [17], [20]. Kafka no se descarta porque no pueda correr en un solo nodo, sino porque lo que más justifica su costo de recursos (particionamiento, replicación y escalado horizontal) queda fuera del Alcance.

## 3.3. Repositorio de series temporales

### Candidatos

- **InfluxDB 1.x OSS:** base de datos de series temporales de propósito específico, con su propio motor de almacenamiento (TSM) [23].
- **TimescaleDB:** base de datos construida sobre PostgreSQL que particiona los datos por tiempo [24].

Se evalúa la rama 1.x de InfluxDB por ser la más simple de las tres, y sigue recibiendo versiones nuevas [25]. La 2.x pasa a Flux como lenguaje de consulta principal y mantiene InfluxQL, el de la 1.x, solo por compatibilidad [26], y la 3.x guarda los datos en archivos Parquet, en el disco local o en un almacenamiento remoto [27]. Ninguno de esos cambios mejora un criterio de la matriz, y la 3.x agrega una complejidad que el Alcance no requiere. Grafana soporta las tres versiones [28].

### Matriz de ponderación

| Criterio | Peso | InfluxDB | TimescaleDB |
|---|---|---|---|
| Footprint de recursos | 0,25 | 4 | 3 |
| Integración nativa con Grafana OSS | 0,20 | 5 | 5 |
| Rendimiento a la cardinalidad esperada | 0,20 | 5 | 3 |
| Madurez y ecosistema | 0,15 | 4 | 5 |
| Licenciamiento frente al compromiso de código abierto | 0,20 | 5 | 3 |
| **Total ponderado** | | **4,60** | **3,70** |

La fila de Grafana no distingue entre candidatos: se mantiene porque es una condición necesaria del Alcance.

### Justificación

**Cardinalidad:** un benchmark publicado por los desarrolladores de TimescaleDB muestra que InfluxDB inserta datos más rápido con baja cardinalidad (su escenario más chico es de 100 dispositivos), mientras que TimescaleDB lo supera, hasta unas 3,5 veces, con alta cardinalidad [24]. El prototipo queda por debajo de ese escenario: unidades a decenas de dispositivos por fuente (A2, 2.3). Que el fabricante de TimescaleDB publique un resultado en contra de su producto le da más peso a ese dato. El benchmark corrió en servidores de 32 vCPU y 192 GB, así que se usa solo como tendencia; a su favor, usó InfluxDB 1.8, de la misma rama 1.x que usa este proyecto. El mismo artículo muestra a TimescaleDB más rápido en la mayoría de las consultas; eso no recibe un criterio propio porque las consultas del prototipo se limitan a los tableros que define el Alcance.

**Footprint:** la diferencia surge de la arquitectura, no de una medición: TimescaleDB necesita un servidor PostgreSQL completo, mientras que InfluxDB 1.x es un motor de propósito específico [23], [24]. El consumo real de InfluxDB se mide en la Fase IV.

**Licencia:** InfluxDB 1.x OSS se publica completo bajo licencia MIT [29]; InfluxDB Enterprise es un producto aparte [28], que este proyecto no usa. TimescaleDB distribuye su núcleo bajo Apache 2.0, pero funciones como la compresión y los agregados continuos van bajo la Timescale License, que permite el uso gratuito autoalojado pero que el propio proyecto no presenta como código abierto [30]. Usar TimescaleDB respetando la Sección V.D obliga a limitarse a su edición Apache 2.0. Por eso InfluxDB recibe 5 y TimescaleDB 3: cumple el compromiso, pero solo sin esas funciones.

### Selección: InfluxDB 1.x OSS

InfluxDB obtiene el mejor total por su ajuste a la cardinalidad esperada, su footprint y su licencia. Usar la rama 1.x es una decisión de alcance para controlar la complejidad del despliegue, no una afirmación de que sea la mejor versión de InfluxDB. La versión exacta dentro de esa rama se fija en la Fase III.

## 3.4. Lenguaje del procesador central, los adaptadores y el simulador

### Candidatos

Go, Python y Node.js. La comparación vale para el procesador central, los adaptadores de ingesta y el módulo de simulación: al ser todos parte del mismo prototipo, conviene usar un único lenguaje y no duplicar las herramientas de compilación, pruebas y contenedores.

### Matriz de ponderación

| Criterio | Peso | Go | Python | Node.js |
|---|---|---|---|---|
| Footprint de recursos (memoria) | 0,30 | 5 | 3 | 2 |
| Rendimiento de API HTTP bajo carga | 0,25 | 5 | 3 | 4 |
| Madurez del ecosistema de clientes | 0,20 | 4 | 5 | 5 |
| Velocidad de desarrollo dado el plazo | 0,25 | 3 | 5 | 3 |
| **Total ponderado** | | **4,30** | **3,90** | **3,35** |

### Justificación

**Footprint y rendimiento:** un benchmark independiente que compara la misma API HTTP en cinco entornos de ejecución midió la menor memoria pico en Go (22 MB), seguido por Python (46 MB) y Node.js (67 MB). En solicitudes por segundo, Go procesó más de 4 veces las de Python en las tres pruebas y entre 1,5 y 2,4 veces las de Node.js [31]. De ahí los puntajes, que siguen el orden medido. El benchmark carga sus datos en memoria antes de empezar, para medir el entorno de ejecución y no la E/S [31]; no reproduce el patrón de este proyecto, que se comunica con brokers y con la base de datos, así que sus cifras de memoria y de velocidad se usan como evidencia orientativa.

**Ecosistema:** para Go, el lenguaje elegido, existen el cliente de NATS con soporte de JetStream [32], el cliente Eclipse Paho para MQTT 5.0 [33] y una biblioteca Modbus TCP que funciona como cliente y como servidor [34], lo que cubre también al simulador. Go recibe 4 y Python y Node.js 5 por valoración propia, por sus ecosistemas más amplios.

**Velocidad de desarrollo:** es una valoración propia. Python recibe 5; Go y Node.js reciben 3, iguales, porque no hay evidencia que los distinga.

### Selección: Go

Go obtiene el mejor total por su footprint y su rendimiento bajo carga, con bibliotecas disponibles para NATS, MQTT y Modbus.

**Prueba de sensibilidad:** esta matriz tiene el margen más chico entre el primero y el segundo (0,40, frente a 0,45 en mensajería y 0,90 en series temporales), y el footprint y la velocidad de desarrollo, dos de sus criterios de mayor peso, se oponen entre Go y Python. Por eso se probó qué pasa si la velocidad de desarrollo gana peso a costa del footprint:

| Footprint | Velocidad de desarrollo | Go | Python | Node.js | Primero |
|---|---|---|---|---|---|
| 0,30 | 0,25 | 4,30 | 3,90 | 3,35 | Go |
| 0,25 | 0,30 | 4,20 | 4,00 | 3,40 | Go |
| 0,20 | 0,35 | 4,10 | 4,10 | 3,45 | Python (por desempate) |
| 0,15 | 0,40 | 4,00 | 4,20 | 3,50 | Python |

Go se mantiene mientras la velocidad de desarrollo no pese 0,15 o más por encima del footprint. Ese escenario contradice la regla de pesos de 3.1, que da el mayor peso a la restricción de hardware en el borde del Alcance.

## 3.5. Contenerización

Se elige Docker con Docker Compose porque permite fijar límites de memoria y CPU por contenedor y declararlos en el archivo de Compose [35], que es lo que exige la restricción de hardware en el borde del Alcance. Podman es una alternativa viable, pero no aporta una ventaja concreta para este caso.

## 3.6. Interfaz de observabilidad

Se elige Grafana OSS autoalojado porque tiene un *data source* nativo y gratuito para InfluxDB [28] y cubre los tableros que define el Alcance. Dellisanti también usa Grafana OSS, y su caso muestra por qué importa el conector nativo: el de MongoDB solo existe en la edición Enterprise, así que tuvo que conectarlo de forma indirecta con un plugin genérico [7]. No se agrega Prometheus: NATS expone sus métricas en JSON por HTTP [20] y los componentes propios pueden escribir las suyas directamente en InfluxDB; el mecanismo se define en A4.

## 3.7. Broker MQTT del entorno simulado

La fuente MQTT elegida en A2 necesita un servidor al que publicar. No se usa el soporte MQTT que trae NATS por dos motivos: implementa solo la versión 3.1.1 y rechaza a los clientes 5.0 [36], que es la versión elegida en A2, y haría que la fuente simulada publique directo en el bus del middleware, salteando el adaptador de ingesta que exige el criterio de Modelo de Datos Canónico (A1.1). Se usa Eclipse Mosquitto, de código abierto y compatible con MQTT 5.0 [37], como parte del entorno simulado y no del middleware: no entra en la tabla siguiente ni en los límites de recursos del middleware.

## 3.8. Stack tecnológico final

| Componente de la arquitectura | Tecnología seleccionada |
|---|---|
| Mensajería y transporte de eventos | NATS con JetStream |
| Repositorio de series temporales | InfluxDB 1.x OSS |
| Lenguaje del procesador central, los adaptadores y el simulador | Go |
| Contenerización | Docker y Docker Compose |
| Interfaz de observabilidad | Grafana OSS |

## Referencias

[16] The Apache Software Foundation, "Introduction" y "Design" (sección Consumer Position), Apache Kafka 4.0 Documentation, consultadas en oct. 2026. [En línea]. Disponibles en: https://kafka.apache.org/40/getting-started/introduction/ y https://kafka.apache.org/40/design/design/

[17] Synadia / NATS.io, "JetStream," NATS Docs, consultada en oct. 2026. [En línea]. Disponible en: https://docs.nats.io/nats-concepts/jetstream

[18] RabbitMQ / Broadcom Inc., "Consumer Acknowledgements and Publisher Confirms," RabbitMQ Documentation, consultada en oct. 2026. [En línea]. Disponible en: https://www.rabbitmq.com/docs/confirms

[19] "Message Broker Throughput: RabbitMQ vs Kafka vs NATS," benchmark independiente, 2026. [En línea]. Disponible en: https://petrolmuffin.github.io/BrokersPerformance/. Código: https://github.com/PetrolMuffin/BrokersPerformance

[20] Synadia / NATS.io, "Server Monitoring," NATS Docs, consultada en oct. 2026. [En línea]. Disponible en: https://docs.nats.io/reference/system/monitor

[21] RabbitMQ / Broadcom Inc., "Monitoring with Prometheus and Grafana," RabbitMQ Documentation, consultada en oct. 2026. [En línea]. Disponible en: https://www.rabbitmq.com/docs/prometheus

[22] The Apache Software Foundation, "Monitoring," Apache Kafka Documentation, Operations, consultada en oct. 2026. [En línea]. Disponible en: https://kafka.apache.org/40/operations/monitoring/

[23] InfluxData, "In-memory indexing and the Time-Structured Merge Tree (TSM)," InfluxDB OSS v1 Documentation, consultada en oct. 2026. [En línea]. Disponible en: https://docs.influxdata.com/influxdb/v1/concepts/storage_engine/

[24] Tiger Data (Timescale), "TimescaleDB vs. InfluxDB," ago. 2018 (actualizado jul. 2023). [En línea]. Disponible en: https://www.tigerdata.com/blog/timescaledb-vs-influxdb-for-time-series-data-timescale-influx-sql-nosql-36489299877

[25] InfluxData, "InfluxDB OSS v1 release notes," InfluxDB OSS v1 Documentation, consultada en oct. 2026. [En línea]. Disponible en: https://docs.influxdata.com/influxdb/v1/about_the_project/release-notes/

[26] InfluxData, "Query data stored in InfluxDB," InfluxDB OSS v2 Documentation, consultada en oct. 2026. [En línea]. Disponible en: https://docs.influxdata.com/influxdb/v2/query-data/

[27] InfluxData, "Install InfluxDB 3 Core," InfluxDB 3 Core Documentation, consultada en oct. 2026. [En línea]. Disponible en: https://docs.influxdata.com/influxdb3/core/install/

[28] Grafana Labs, "InfluxDB data source," Grafana Documentation, consultada en oct. 2026. [En línea]. Disponible en: https://grafana.com/docs/grafana/latest/datasources/influxdb/

[29] InfluxData, "influxdb, rama master-1.x: LICENSE (MIT License)," GitHub, consultada en oct. 2026. [En línea]. Disponible en: https://github.com/influxdata/influxdb/blob/master-1.x/LICENSE

[30] Tiger Data, "Software Licensing: Timescale License (TSL)," Legal / Licenses, consultada en oct. 2026. [En línea]. Disponible en: https://www.tigerdata.com/legal/licenses

[31] S. Wortham, "Performance Benchmarking: Bun vs. C# vs. Go vs. Node.js vs. Python," World Wide Technology, jun. 2023. [En línea]. Disponible en: https://www.wwt.com/blog/performance-benchmarking-bun-vs-c-vs-go-vs-nodejs-vs-python (planilla de resultados: https://docs.google.com/spreadsheets/d/1m5NtMAyYpWqiPOLaD2-VBqX22qi0u6V7tsQD8n9ai0E)

[32] NATS.io, "nats.go: Golang client for NATS," GitHub, consultada en oct. 2026. [En línea]. Disponible en: https://github.com/nats-io/nats.go

[33] Eclipse Foundation, "paho.golang: Eclipse Paho MQTT V5 Go client," GitHub, consultada en oct. 2026. [En línea]. Disponible en: https://github.com/eclipse-paho/paho.golang

[34] S. Vetter, "modbus: Go Modbus client and server library," GitHub, consultada en oct. 2026. [En línea]. Disponible en: https://github.com/simonvetter/modbus

[35] Docker Inc., "Compose Deploy Specification," Docker Docs, consultada en oct. 2026. [En línea]. Disponible en: https://docs.docker.com/reference/compose-file/deploy/

[36] Synadia / NATS.io, "MQTT," NATS Docs, configuración del servidor, consultada en oct. 2026. [En línea]. Disponible en: https://docs.nats.io/running-a-nats-service/configuration/mqtt

[37] Eclipse Foundation, "Eclipse Mosquitto: An open source MQTT broker," consultada en oct. 2026. [En línea]. Disponible en: https://mosquitto.org/
