# A1 — Revisión Bibliográfica del Estado del Arte

## 1. Criterios de Análisis (A1.1)

Para evaluar de manera sistemática las soluciones existentes frente a las restricciones del middleware propuesto, se establecen los siguientes criterios:

* **Desacoplamiento mediante Eventos (EDA):** Capacidad de aislar productores y consumidores física y temporalmente mediante mecanismos de mensajería asíncrona.
* **Heterogeneidad e Ingesta:** Capacidad de interceptar e integrar datos provenientes de distintas fuentes, protocolos y formatos, considerando mecanismos de comunicación como *polling* y publicación/suscripción (*pub/sub*).
* **Modelo de Datos Canónico (Unificación Semántica):** Capacidad de transformar datos heterogéneos en el origen hacia un formato estandarizado y común, desacoplando la estructura de las fuentes de los componentes posteriores del pipeline.
* **Adecuación a Edge Computing:** Requerimientos de recursos computacionales, especialmente consumo de memoria y CPU, para su ejecución en entornos restringidos y contenerizados.
* **Resiliencia y Persistencia Local:** Disponibilidad de mecanismos de almacenamiento temporal, *buffering* y gestión de contrapresión (*backpressure*) ante caídas, indisponibilidad o degradación del componente de destino (*sink*).
* **Observabilidad del Pipeline:** Capacidad de instrumentar y exponer métricas internas relacionadas con el comportamiento del flujo, tales como latencia de ingesta, pérdida de mensajes, tasas de error y estado de los componentes.

---

# 2. Análisis de Antecedentes y Soluciones Existentes (A1.2)

## 2.1. Metodología del análisis

Se aplican los seis criterios definidos en A1.1 sobre las cuatro soluciones técnicas relevadas como antecedentes (Node-RED, eKuiper, la infraestructura de Dellisanti para redes LoRa, y el pipeline zero-copy de Su & Zhang), con el objetivo de identificar sistemáticamente qué combinación de capacidades ya existe en el estado del arte y cuál permanece como brecha a cubrir por el middleware propuesto.

## 2.2. Matriz comparativa

| Criterio | Node-RED [3] | eKuiper [2] | Dellisanti (2025) [1] | Su & Zhang (2026) [4] |
|---|---|---|---|---|
| Desacoplamiento mediante Eventos (EDA) | Cumple | Cumple | Cumple | Parcial |
| Heterogeneidad e Ingesta | Cumple | Cumple | Parcial | Sin evidencia† |
| Modelo de Datos Canónico | No cumple | Parcial | No cumple (no genérico) | No cumple (no declarado)‡ |
| Adecuación a Edge Computing | Parcial | Cumple | Parcial | Cumple |
| Resiliencia y Persistencia Local | No cumple (no nativo) | Cumple | No documentado* | Sin evidencia† |
| Observabilidad del Pipeline | No cumple (no nativo) | Cumple | Parcial | Sin evidencia† |

*No documentado: criterio analizado en profundidad contra la fuente completa (o las secciones relevantes) sin hallar el mecanismo — ausencia confirmada, no ausencia de búsqueda.
†Sin evidencia: la fuente relevada hasta el momento es parcial (solo resumen e introducción del artículo de Su & Zhang); el criterio queda pendiente de confirmar contra el texto completo.
‡No cumple (no declarado): a diferencia de los demás criterios marcados "Sin evidencia" para esta fuente, el resumen del artículo enumera explícitamente sus cuatro contribuciones (a-d), todas relativas a mecanismos de ejecución, memoria y concurrencia; ninguna refiere a un modelo semántico o esquema de datos. La ausencia en una enumeración que se presenta como exhaustiva es un indicio razonable —no una confirmación absoluta— de que el criterio queda fuera del alcance declarado del trabajo.
"No cumple (no nativo)" indica que la capacidad no está integrada por defecto en la plataforma, sin descartar que exista mediante configuración adicional, plugins de terceros o desarrollo propio — distinto de una ausencia estructural. "No cumple (no genérico)" indica que existe una estructura de datos definida, pero específica del caso de uso relevado, no una capa de abstracción semántica aplicable a fuentes heterogéneas arbitrarias.

## 2.3. Detalle por tecnología

### A. Node-RED [3]

- **EDA:** cumple estructuralmente — es una plataforma de programación basada en flujos orientada a eventos, con nodos que reaccionan a mensajes entrantes.
- **Heterogeneidad e Ingesta:** cumple — cuenta con un ecosistema extenso de nodos comunitarios que cubren protocolos industriales comunes (Modbus, OPC-UA, MQTT, HTTP, Serial, entre otros).
- **Modelo de Datos Canónico:** no cumple de forma nativa — los mensajes viajan como un objeto `msg.payload` sin un esquema estandarizado impuesto por la plataforma; la normalización semántica queda librada a la lógica ad-hoc que el desarrollador escriba en cada flujo.
- **Adecuación a Edge Computing:** parcial — corre sobre el runtime de Node.js, lo cual es viable en dispositivos de borde (Raspberry Pi, gateways industriales) pero no está optimizado específicamente para huella mínima de memoria/CPU como sí lo está eKuiper.
- **Resiliencia y Persistencia Local:** no cumple de forma nativa — el almacenamiento de contexto es en memoria y efímero por defecto; la persistencia entre reinicios requiere configurar un *context store* basado en sistema de archivos o soluciones de terceros, y no existe un mecanismo nativo de backpressure o *buffering* ante caída del destino.
- **Observabilidad del Pipeline:** no cumple de forma nativa — no expone métricas internas de latencia, pérdida de mensajes o estado de componentes; requiere nodos de dashboard externos o plataformas comerciales de terceros para monitoreo avanzado.

### B. eKuiper [2]

- **EDA:** cumple — motor de reglas orientado a streams, con soporte nativo de fuentes pub/sub (MQTT, bus de mensajes EdgeX).
- **Heterogeneidad e Ingesta:** cumple — arquitectura extensible mediante plugins de Source, Función y Sink.
- **Modelo de Datos Canónico:** parcial — permite filtrar y transformar datos mediante reglas SQL ligeras, pero no impone un modelo semántico canónico formal compartido entre fuentes heterogéneas; la unificación es específica de cada regla, no un esquema común a nivel de plataforma.
- **Adecuación a Edge Computing:** cumple — es la solución explícitamente diseñada para esta restricción, con un paquete de núcleo de aproximadamente 4,5 MB y una huella de memoria inicial cercana a los 10 MB.
- **Resiliencia y Persistencia Local:** cumple — soporta niveles de calidad de servicio (*at-most-once*, *at-least-once*, *exactly-once*) con checkpointing periódico del estado, y un mecanismo de cacheo en memoria y disco en los sinks que reintenta el envío tras fallas de conectividad.
- **Observabilidad del Pipeline:** cumple — expone métricas nativas por regla y por operador (longitud de buffer, conteo de excepciones, estado de conexión, latencia) integrables directamente con Prometheus/Grafana.

### C. Infraestructura para redes LoRa (Dellisanti, 2025) [1]

- **EDA:** cumple. Combina Kafka (sincronización entre microservicios e ingesta de medidas) con MQTT (control y configuración del hardware en tiempo real), ambos justificados explícitamente por el desacoplamiento temporal que ofrecen.
- **Heterogeneidad e Ingesta:** parcial. Admite múltiples tecnologías de enlace por nodo (LoRa, Bluetooth), pero toda la telemetría converge a un esquema fijo (`Measure`), sin traducción de protocolos industriales heterogéneos.
- **Modelo de Datos Canónico:** no cumple. El esquema `Measure` es específico del caso de uso, no una capa de abstracción semántica genérica.
- **Adecuación a Edge Computing:** parcial. Solo el segmento Gateway↔hardware está optimizado para restricciones de borde (MQTT/Mosquitto); el Core Network (cuatro microservicios, Postgres, Mongo, Kafka, Keycloak) es una arquitectura de backend pesada, no pensada para el borde.
- **Resiliencia y Persistencia Local:** no documentado, tras análisis de las cuatro secciones relevadas (Sensor Manager, Measure Manager, Settings Manager, API Gateway/IAM). El trabajo sí describe mecanismos de persistencia, pero de un tipo distinto al que exige el criterio: la durabilidad de los tópicos de Kafka (que habilita el consumo diferido y ya se contempla en EDA), la confirmación por *ack* en el canal de comandos del Settings Manager, y el cumplimiento ACID de PostgreSQL. Ninguno de estos aborda el escenario específico del criterio — *buffering* local en el Gateway ante la pérdida de conectividad hacia el *sink* (Kafka) — que no se documenta en ninguna de las secciones analizadas.
- **Observabilidad del Pipeline:** parcial. El *heartbeat* del Gateway (`isalive`/`arealive`) cubre el estado de componentes, pero no hay métricas de latencia, pérdida de mensajes o errores del propio pipeline.

### D. Zero-Copy Lock-Free Data Pipeline — LZDP (Su & Zhang, 2026) [4]

Framework de 3 capas (ingesta, ejecución/procesamiento, gestión de recursos) que reemplaza mecanismos de sincronización tradicionales por colas lock-free y ejecutores de memoria compartida sin copia, posicionándose explícitamente como alternativa a Kafka para el borde.

> **Nota de alcance:** a diferencia de los tres antecedentes anteriores, de este artículo solo se relevaron el resumen y la introducción. Los criterios marcados como "sin evidencia" no están descartados — quedan pendientes de confirmar contra las secciones de metodología y evaluación experimental del paper completo.

- **EDA:** parcial. Implementa un modelo multi-productor/consumidor mediante colas lock-free, lo que da desacoplamiento temporal — pero opera a nivel de hilos/memoria compartida dentro de un mismo proceso/nodo, no como un bus de mensajería distribuido entre servicios físicamente separados (de hecho, el paper cuestiona explícitamente el modelo distribuido de Kafka por su sobrecarga de coordinación entre nodos).
- **Heterogeneidad e Ingesta:** sin evidencia en lo relevado. El resumen y la introducción mencionan genéricamente sensores, UAVs y controladores industriales como fuentes, sin describir mecanismos de traducción de protocolos o ingesta multi-formato — a confirmar en las secciones no relevadas.
- **Modelo de Datos Canónico:** no cumple (no declarado). El resumen enumera explícitamente las cuatro contribuciones del trabajo — todas relativas a mecanismos de copia cero, ejecución y concurrencia — sin mencionar ningún esquema o modelo semántico de datos. Al tratarse de una enumeración que se presenta como exhaustiva, su ausencia es un indicio razonable de que el problema queda fuera del alcance del trabajo, aunque no una confirmación absoluta sin el texto completo.
- **Adecuación a Edge Computing:** cumple. Es el objetivo central del trabajo — diseñado explícitamente contra las restricciones de recursos del borde, contrastando su liviandad con la incompatibilidad de Kafka en dispositivos edge. El propio resumen reporta mejoras de 3x a 4x en latencia y throughput frente a "frameworks comparativos" en microbenchmarks con distinto número de hilos y tamaños de mensaje — sin especificar en el resumen cuáles son esos frameworks comparativos ni si Kafka es uno de ellos.
- **Resiliencia y Persistencia Local:** sin evidencia en lo relevado. Se menciona *exactly-once semantics* como uno de los objetivos de diseño a balancear, pero el resumen y la introducción no detallan ningún mecanismo de buffering o backpressure ante caída del destino.
- **Observabilidad del Pipeline:** sin evidencia en lo relevado. No se menciona instrumentación ni métricas expuestas del comportamiento del flujo en las secciones disponibles.

## 2.4. Síntesis de la brecha

El contraste entre los cuatro antecedentes revela un patrón consistente: ninguno satisface simultáneamente los seis criterios, y las capacidades que sí cubren tienden a ser mutuamente excluyentes en lugar de acumulativas.

Node-RED y la infraestructura de Dellisanti resuelven bien el desacoplamiento por eventos combinando protocolos de mensajería (pub/sub y, en el segundo caso, una combinación deliberada de Kafka y MQTT según el propósito del canal), pero ninguno impone una unificación semántica formal de los datos ingeridos, y ambos dejan la observabilidad del propio pipeline como una capacidad parcial o delegada a herramientas externas. eKuiper es la solución más completa del conjunto: satisface con solidez la adecuación a edge, la resiliencia y la observabilidad, pero su unificación semántica ocurre a nivel de regla individual, no como una capa canónica de la plataforma. El framework LZDP de Su y Zhang, por su parte, optimiza al extremo la eficiencia de recursos y la concurrencia dentro de un único nodo, y opera a una escala (intra-proceso) distinta de la que exige un middleware de integración distribuido; su resumen no declara ningún mecanismo de unificación semántica entre las cuatro contribuciones que enumera explícitamente, y su cobertura de heterogeneidad, resiliencia y observabilidad permanece sin evidencia en lo relevado hasta el momento (resumen e introducción), pendiente de confirmación contra el texto completo.

De este contraste se desprende que la combinación de un **Modelo de Datos Canónico formal**, una **Observabilidad del Pipeline** de primer orden y una **Resiliencia** explícita ante fallos del canal de telemetría — actuando de manera simultánea sobre fuentes de protocolo industrial heterogéneo y desplegada íntegramente en el borde — no se evidencia cubierta en los antecedentes relevados. Cada solución resuelve un subconjunto de estas dimensiones de forma sólida, pero ninguna las integra en una arquitectura única. Este es precisamente el espacio que ocupa la propuesta del presente Trabajo Final.

## Referencias

[1] C. Dellisanti, "Open-Source Microservices IoT Infrastructure for Monitoring LoRa-based Industrial Sensor Networks," Tesis de Maestría, Dept. Automática e Informática, Politecnico di Torino, Turín, Italia, 2025. [En línea]. Disponible en: https://webthesis.biblio.polito.it/36356/1/tesi.pdf

[2] Linux Foundation (LF Edge), "eKuiper: Ultra-lightweight IoT Edge Data Analytics and Stream Processing Engine," Core Documentation & Architecture Overview, 2024. [En línea]. Disponible en: https://ekuiper.org/

[3] OpenJS Foundation, "Node-RED: Low-code programming for event-driven applications," Flow Engine Runtime Documentation, 2024. [En línea]. Disponible en: https://nodered.org/

[4] Y. Su y J. Zhang, "A zero-copy lock-free data pipeline for edge streaming," Information Sciences, vol. 695, 2026.