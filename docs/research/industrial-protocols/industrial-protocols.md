# A2. Relevamiento de Protocolos Industriales Comunes

## 2.1. Alcance de la actividad

Esta actividad revisa protocolos de comunicación usados en el sector productivo para elegir las dos fuentes heterogéneas que simulará el prototipo (Alcance del Trabajo, Sección VIII.A). La evaluación de herramientas de software corresponde a A3. Se buscó cubrir los mecanismos de adquisición que menciona el criterio de Heterogeneidad e Ingesta de A1.1 (*polling* y *pub/sub*) y la convivencia de equipos de distintas generaciones descripta en el anteproyecto (Sección I).

Se revisaron cinco protocolos de categorías distintas. No se buscó exhaustividad, sino cubrir paradigmas diferentes:

| Protocolo | Categoría | Paradigma de comunicación |
|---|---|---|
| Modbus (RTU/TCP) | Protocolo de campo legado | Cliente/servidor (*polling*) |
| OPC UA | Estándar con modelo de información | Cliente/servidor y *pub/sub* |
| MQTT | Mensajería liviana para IoT | *Pub/sub* |
| PROFINET | Ethernet industrial en tiempo real | Cíclico en tiempo real (RT e IRT) |
| LoRaWAN | Red de área amplia y baja potencia (LPWAN) | Estrella de estrellas, a través de gateways |

## 2.2. Detalle por protocolo

### A. Modbus (RTU y TCP) [11]

Protocolo de comunicación industrial que su propia especificación describe como el estándar de facto de la industria para comunicación serie desde 1979, mantenido por Modbus Organization [11]. Funciona por solicitud y respuesta: el cliente envía una consulta con un código de función y el servidor devuelve los datos pedidos o un mensaje de error. El dispositivo no envía datos por iniciativa propia: toda lectura requiere una consulta (*polling*).

### B. OPC UA [12]

Estándar de la OPC Foundation. A diferencia de Modbus, no transporta solo valores: define un modelo de información (*Address Space*) que representa objetos con sus variables y, junto con ellas, sus tipos, propiedades y relaciones con otros objetos. Funciona como cliente/servidor y, desde la Parte 14 de la especificación, también por publicación/suscripción [12].

### C. MQTT 5.0 [13]

Protocolo de mensajería por publicación/suscripción: los clientes publican mensajes en un servidor, que los reenvía a los clientes suscritos. Fue publicado como estándar OASIS en 2019. Está pensado para entornos restringidos, con poco código y ancho de banda limitado, y no impone ninguna estructura al contenido de los mensajes. Ofrece tres niveles de calidad de servicio (*at most once*, *at least once*, *exactly once*), que se aplican a la entrega de cada mensaje entre un emisor y un receptor [13]. Este trabajo usa la versión 5.0, la última publicada por OASIS a la fecha.

### D. PROFINET [14]

Estándar de Ethernet industrial mantenido por PROFIBUS & PROFINET International (PI). Intercambia datos de entrada y salida de forma cíclica y en tiempo real (RT), en la misma red que el tráfico TCP/IP común. Su variante más exigente, IRT (tiempo real isócrono), necesita sincronización y reserva de ancho de banda por hardware, y corresponde a la clase de conformidad CC-C; a partir de esa clase, PI exige hardware específico en el controlador, en los switches y en los dispositivos [14].

### E. LoRaWAN [15]

Protocolo de red de área amplia y baja potencia de la LoRa Alliance, pensado para dispositivos a batería que envían pocos datos a larga distancia. Usa una topología de estrella de estrellas: los gateways reenvían los mensajes entre los dispositivos y un servidor de red [15]. LoRaWAN es el protocolo de red completo; LoRa es la técnica de modulación de radio sobre la que se apoya. La distinción importa porque el antecedente de Dellisanti (A1.2) usa LoRa solo entre los sensores y el gateway, sin la pila LoRaWAN [7].

## 2.3. Selección para el módulo de simulación

Se descarta PROFINET porque lo que lo distingue es su comunicación de tiempo real, y evaluar ese comportamiento excede el alcance del prototipo, que no mide tiempos de ciclo. Su variante más exigente, IRT, requiere además hardware específico, que no está disponible en un laboratorio contenerizado [14], y simular solo el tráfico TCP/IP que lo acompaña no ejercitaría nada propio de PROFINET. El descarte responde al alcance, no a su relevancia industrial.

Se descarta también LoRaWAN. No es que no pueda simularse: el prototipo no evalúa la comunicación inalámbrica, y sumar esa pila agregaría complejidad sin aportar a los objetivos de ingesta, normalización y observabilidad.

De los tres restantes se eligen Modbus TCP y MQTT. El Alcance pide dos fuentes que representen distintos paradigmas de comunicación y distintas formas de estructurar los datos (Sección VIII.A). Estos dos funcionan sobre TCP, se simulan directamente en software y juntos reproducen esas diferencias, además de la convivencia de equipos de distintas generaciones:

- **Dos generaciones de equipos:** Modbus representa a los equipos legados que solo responden cuando se los consulta; MQTT, a los dispositivos conectados más recientes, que publican sus datos por mensajería. Es la convivencia que describe el anteproyecto (Sección I). Por eso la fuente MQTT simulada es un dispositivo que publica por MQTT, no necesariamente un equipo industrial que use ese protocolo de forma nativa.
- **Paradigma de comunicación:** Modbus TCP requiere consultas iniciadas por el cliente (*polling*); MQTT entrega los mensajes por publicación/suscripción. El pipeline de ingesta tiene que soportar ambos mecanismos, como pide el criterio de Heterogeneidad e Ingesta de A1.1.
- **Representación de los datos:** Modbus TCP expone sus datos en tablas de bits y de registros de 16 bits, y el significado de cada dirección (qué variable es, con qué escala y en qué unidad) depende del mapa de datos de cada dispositivo, porque el protocolo no lo define [11]. En MQTT, la estructura del mensaje la define la aplicación. Parte de esta diferencia viene del protocolo y parte la fija el diseño experimental: las dos fuentes simuladas usarán representaciones distintas (por ejemplo, registros escalados en Modbus y JSON con nombres y unidades propios en MQTT), que el pipeline deberá llevar al modelo común.

Frente a OPC UA, MQTT da el contraste más claro con Modbus: es *pub/sub* de por sí y no trae un modelo de información propio, así que toda la estructura de los datos queda a cargo del middleware, que es lo que el prototipo busca evaluar. En OPC UA, el modelo de información aporta tipos, propiedades y relaciones que pueden facilitar la interpretación de los datos, pero igual requiere un mapeo hacia el modelo canónico. Como el Alcance fija dos fuentes (Sección VIII.A), OPC UA queda como extensión futura, no por una limitación del protocolo.

**Supuesto de carga:** el módulo de simulación generará del orden de unidades a decenas de dispositivos simulados por protocolo, cada uno con unas pocas variables. Es un supuesto de diseño propio de un prototipo de laboratorio, y es el que A3 usa para elegir el repositorio de series temporales (A3, 3.3). La cantidad exacta se fija en Fase III dentro de ese orden de magnitud; si resultara bastante mayor, la elección de A3 debe revisarse.

## Referencias

[11] Modbus Organization, Inc., "MODBUS Application Protocol Specification V1.1b3," abr. 2012. [En línea]. Disponible en: https://www.modbus.org/file/secure/modbusprotocolspecification.pdf

[12] OPC Foundation, "OPC Unified Architecture (OPC UA)," especificación en línea (Parte 3: Address Space Model; Parte 14: PubSub), versión 1.05, consultada en oct. 2026. [En línea]. Disponible en: https://reference.opcfoundation.org/

[13] OASIS, "MQTT Version 5.0. OASIS Standard," 07 mar. 2019. [En línea]. Disponible en: https://docs.oasis-open.org/mqtt/mqtt/v5.0/mqtt-v5.0.html

[14] PROFIBUS & PROFINET International (PI), "PROFINET IO Conformance Classes," Guideline for PROFINET IO, Order No. 7.042, V1.1, mar. 2011. [En línea]. Disponible en: https://se.profibus.com/fileadmin/media/downloadsection/supplementary_document/PNIO-CCs_7042_V11_Mar11.pdf

[15] LoRa Alliance, "TS001-1.0.4 LoRaWAN L2 1.0.4 Specification," oct. 2020. [En línea]. Disponible en: https://resources.lora-alliance.org/home/ts001-1-0-4-lorawan-l2-1-0-4-specification
