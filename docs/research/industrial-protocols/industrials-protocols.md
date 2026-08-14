# A2 — Relevamiento de Protocolos Industriales Comunes

## 2.1. Alcance de la actividad

El objetivo de esta actividad no es evaluar herramientas de software (eso corresponde a A3, selección del stack tecnológico), sino relevar los **protocolos de comunicación** más representativos del sector productivo, con el fin de fundamentar la elección de las dos fuentes heterogéneas que simulará el prototipo (según el Alcance del Trabajo). Se priorizaron protocolos que, en conjunto, cubran los distintos paradigmas de comunicación mencionados en el criterio de Heterogeneidad e Ingesta de A1.1 (*polling* vs. *pub/sub*), así como la convivencia real de maquinaria de distintas generaciones descripta en la Descripción del Problema del proyecto.

Se relevaron cinco protocolos, elegidos por representar categorías distintas del panorama industrial — no se buscó exhaustividad, sino cobertura de paradigmas diversos:

| Protocolo | Categoría | Paradigma de comunicación |
|---|---|---|
| Modbus (RTU/TCP) | Fieldbus legado | Cliente/servidor (*polling*) |
| OPC UA | Estándar semántico moderno | Cliente/servidor + Pub/Sub (desde Parte 14) |
| MQTT | Mensajería ligera IoT/Edge | Pub/Sub |
| PROFINET | Ethernet industrial en tiempo real | Cíclico determinístico |
| LoRaWAN | Red de área amplia de baja potencia (LPWAN) | Estrella, uplink/downlink |

## 2.2. Detalle por protocolo

### A. Modbus (RTU / TCP) [11]

Protocolo de comunicación industrial publicado originalmente por Modicon en 1979 para sus controladores lógicos programables — bajo la denominación histórica maestro/esclavo —, hoy mantenido por Modbus Organization, Inc. Opera bajo un modelo cliente/servidor: el cliente envía una consulta con un código de función y el servidor responde con los datos solicitados o un mensaje de error. En el modelo Modbus RTU/TCP tradicional, que es el que caracteriza esta actividad, no existe push espontáneo desde el dispositivo — toda lectura requiere una consulta activa (*polling*); implementaciones o mecanismos complementarios (p. ej. reporte por excepción sobre pasarelas específicas) quedan fuera del alcance de esta caracterización. Es de especificación abierta y de uso libre, lo que explica su persistencia como estándar de facto en PLCs y equipamiento de generaciones anteriores.

### B. OPC UA (IEC 62541) [12]

Estándar internacional (IEC 62541) desarrollado por la OPC Foundation, sucesor de OPC Classic. A diferencia de Modbus, no transporta solo valores crudos: define un modelo de información orientado a objetos (*Address Space*) que permite exponer metadatos, tipos y relaciones semánticas junto con cada variable. Soporta múltiples mapeos de transporte (binario propio, HTTPS, WebSocket) y, desde la Parte 14 de la especificación, un modo de publicación/suscripción (OPC UA PubSub) con mapeos a MQTT y AMQP. Es uno de los estándares utilizados para interoperabilidad semántica en arquitecturas de Industria 4.0.

### C. MQTT (OASIS Standard, v5.0) [13]

Protocolo de mensajería cliente/servidor de publicación/suscripción, estandarizado por OASIS (y también como ISO/IEC 20922). Diseñado explícitamente para entornos restringidos — bajo ancho de banda, alta latencia o conectividad intermitente — con una sobrecarga de transporte mínima. Ofrece tres niveles de calidad de servicio (*at most once*, *at least once*, *exactly once*) y un mecanismo de notificación ante desconexiones anómalas (*Last Will*). Es agnóstico al contenido del payload, por lo que no impone estructura semántica a los datos transportados.

### D. PROFINET (IEC 61158 / IEC 61784-2) [14]

Estándar de Ethernet industrial mantenido por PROFIBUS & PROFINET International (PI), sucesor de PROFIBUS. Define comunicación cíclica determinística sobre Ethernet estándar, con tres clases de conformidad según el nivel de tiempo real requerido: NRT (no determinístico, basado en TCP/IP estándar), RT (tiempo real) e IRT (tiempo real isócrono, sincronizado por hardware vía IEEE 1588/PTP) — los valores concretos de latencia de cada clase dependen de la configuración de red y no se citan aquí por no ser necesarios para el argumento de esta actividad. Es uno de los protocolos más usados en dispositivos Siemens y en aplicaciones de control de movimiento.

### E. LoRaWAN [15]

Protocolo de red de área amplia de baja potencia (LPWAN), especificado por la LoRa Alliance, orientado a dispositivos alimentados por batería que transmiten pequeños volúmenes de datos a largas distancias. Define una topología en estrella entre dispositivos finales y *gateways*, con parámetros regionales (frecuencias, tasas de datos) publicados como documentos complementarios a la especificación de capa de enlace. Es el protocolo empleado, por ejemplo, en la infraestructura de sensores analizada en el antecedente de Dellisanti (A1.2).

## 2.3. Selección para el módulo de simulación

De los cinco protocolos relevados, se descarta PROFINET por exigir una pila de red determinística y hardware de sincronización que exceden el alcance de un prototipo de laboratorio. Se descarta también LoRaWAN, no por su relevancia conceptual — de hecho ya aparece como antecedente en A1.2 — sino por una razón operativa: simularlo con fidelidad exigiría reproducir una capa de radiofrecuencia y un *gateway* físico, una complejidad de emulación desproporcionada frente a Modbus TCP y MQTT, que son protocolos basados en sockets TCP directamente simulables en software sin infraestructura de radio. Entre los tres restantes, se seleccionan **Modbus TCP** y **MQTT** para el módulo de simulación de dispositivos industriales, dejando **OPC UA** como candidato de extensión futura si el cronograma lo permite.

La elección de Modbus y MQTT aporta heterogeneidad relevante para los objetivos del prototipo y para validar el Modelo de Datos Canónico, en dos ejes simultáneos:

- **Paradigma de comunicación:** Modbus exige *polling* activo (consulta periódica desde el cliente); MQTT opera bajo publicación/suscripción (*pub/sub*). Esto obliga a que el pipeline de ingesta soporte ambos mecanismos, tal como exige el criterio de Heterogeneidad e Ingesta de A1.1.
- **Estructura del dato:** Modbus entrega valores crudos sin tipado ni unidades (registros numéricos posicionales); MQTT transporta un payload arbitrario, típicamente JSON con estructura propia por fuente. Ambos casos requieren que el Modelo de Datos Canónico resuelva una unificación semántica genuina, en lugar de una simple traducción de formato.

El módulo de simulación generará un número reducido de variables por fuente, consistente con un prototipo de laboratorio — este supuesto de baja cardinalidad es el que A3 utiliza para fundamentar la elección del repositorio de series temporales. La cantidad exacta de nodos y variables simuladas por protocolo es un parámetro de configuración que se define en Fase III.

La incorporación de OPC UA queda prevista como una posible extensión futura, al aportar además heterogeneidad semántica respecto de Modbus.

## Referencias

[11] Modbus Organization, Inc., "MODBUS Application Protocol Specification V1.1b3," Apr. 2012. [En línea]. Disponible en: https://www.modbus.org/file/secure/modbusprotocolspecification.pdf

[12] OPC Foundation, "OPC Unified Architecture (OPC UA) — IEC 62541," 2011 (actualizado 2015). [En línea]. Disponible en: https://opcfoundation.org/about/opc-technologies/opc-ua/

[13] OASIS, "MQTT Version 5.0. OASIS Standard," 07 mar. 2019. [En línea]. Disponible en: https://docs.oasis-open.org/mqtt/mqtt/v5.0/os/mqtt-v5.0-os.html

[14] PROFIBUS & PROFINET International (PI), "PROFINET Technology," IEC 61158 / IEC 61784-2. [En línea]. Disponible en: https://www.profinet.com/

[15] LoRa Alliance, "LoRaWAN Specification (TS001) and Regional Parameters," 2021. [En línea]. Disponible en: https://resources.lora-alliance.org/technical-specifications