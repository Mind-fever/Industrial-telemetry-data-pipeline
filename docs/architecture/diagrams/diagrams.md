# A6 — Elaboración de Diagramas de Flujo de Datos y Despliegue

## Nota sobre la notación utilizada

Mermaid (`flowchart`) se utiliza como notación gráfica unificada para los tres diagramas, priorizando consistencia y legibilidad entre ellos.

---

## 6.1. Diagrama de flujo de datos

**Archivo:** `A6_1_diagrama_flujo_datos.mermaid`

Muestra el recorrido completo del dato de telemetría — el flujo principal del diagrama — desde los emuladores hasta Grafana, señalando explícitamente el punto donde el dato deja de ser crudo (naranja) y pasa a ser canónico (azul), y de ahí a almacenado en InfluxDB (verde) — se usa esta etiqueta y no "persistido" a secas para no confundir este almacenamiento histórico con la persistencia de tránsito que ya provee JetStream (A4.5), que cumple una función distinta. Las métricas de salud del pipeline se representan como flujo secundario, con flechas punteadas, para no confundirlas con el recorrido principal de telemetría.

Sale directamente de A4.2 (componentes), A4.3-A4.4 (interfaces y mecanismos: Modbus TCP, MQTT, NATS/JetStream, Line Protocol) y A5: se distingue visualmente la transición dato crudo → dato canónico → dato almacenado en InfluxDB, formalizada campo por campo en A5.4-A5.5. El color es una convención visual para esa distinción, no una decisión arquitectónica en sí misma.

## 6.2. Diagrama de arquitectura lógica

**Archivo:** `A6_2_arquitectura_logica.mermaid`

Representa los bloques funcionales en un nivel de abstracción mayor que 6.1, sin mecanismos de protocolo, puertos ni nombres de librerías. Dos decisiones de diseño de A4 quedan visualmente explícitas acá: (a) la Capa de Ingesta se dibuja con dos mecanismos internos distintos (polling vs. pub/sub) que convergen en el mismo contrato de entrada lógico hacia el Procesador Central (A5.2.1) — un adaptador por protocolo (patrón *Adapter* [26], A4.2; la fuente funda la vigencia general del patrón, no la corrección de esta instancia particular, que se sustenta en A4/A5), no un único "Adaptador Industrial" que conozca todos los protocolos internamente. Esto permite agregar en el futuro un protocolo adicional (p. ej. OPC UA o Modbus RTU, ya previstos como extensión en A2) sin requerir modificaciones en el Procesador Central, siempre que la nueva fuente satisfaga ese mismo contrato de entrada — para MQTT, ese contrato lo materializa el propio Procesador Central y no un adaptador dedicado, tal como aclara A5.2.1. (b) El Bus de Mensajería se dibuja separando visualmente productor de consumidor, pero no es una frontera puramente conceptual: es también el componente activo que recibe y publica los mensajes y sostiene la persistencia de tránsito (*Publish-Subscribe Channel* [6], A4.5), tal como detalla A4.5.

Sale de A4.2 (bloques y responsabilidades), A4.5 (desacoplamiento) y A5 (el Procesador Central es, conceptualmente, el punto de aplicación del Modelo Canónico).

## 6.3. Diagrama de despliegue

**Archivo:** `A6_3_diagrama_despliegue.mermaid`

Baja el diagrama lógico a su forma de ejecución real: los componentes ejecutables se despliegan en contenedores dentro de una única estación de trabajo, comunicándose por una red Docker interna — con la excepción de Grafana, que además publica un puerto hacia el host como único punto de acceso humano al sistema. El bridge MQTT no aparece como contenedor propio porque es una capacidad del contenedor NATS, no un componente separado. No se incluyen pasarelas de red externas ni conectividad a la nube, conforme a la exclusión explícita del Alcance. Los contenedores que corresponden a componentes con restricción de recursos explícita en A4/A3 (NATS, Procesador, Adaptador Modbus, Módulo de Persistencia, InfluxDB) se marcan con la nota "límite mem/cpu". El diagrama representa relaciones de comunicación lógicas entre componentes, no configuración de red concreta — los puertos, nombres de servicio y demás parámetros de despliegue son detalle de configuración que se deja para Fase III.

Sale del Alcance (restricción de estación única y de recursos), A3 (qué tecnología corre en cada contenedor) y A4.2/A4.5 (qué componentes existen y cómo se conectan).

## 6.4. Mapeo arquitectura lógica → despliegue

| Componente lógico (A4) | Implementación / despliegue |
|---|---|
| Emulador Modbus | Contenedor Go |
| Emulador MQTT | Contenedor Go |
| Adaptador Modbus | Contenedor Go — cliente Modbus TCP (polling) + publicador NATS |
| Ingesta MQTT (bridge nativo) | Configuración del contenedor NATS (listener MQTT habilitado, que traduce cada mensaje MQTT entrante a un mensaje NATS sobre el subject equivalente, consumible por el Procesador Central) — sin contenedor propio |
| Procesador Central / Modelo de Datos Canónico | Contenedor Go — suscriptor NATS + lógica de transformación de A5 |
| Bus de mensajería | Contenedor NATS Server, JetStream habilitado |
| Módulo de Persistencia | Contenedor Go — consumidor JetStream *durable* + cliente InfluxDB; incluye la recolección periódica de métricas nativas de NATS (A4.2, A4.6) |
| Repositorio de series temporales | Contenedor InfluxDB (OSS) |
| Interfaz de observabilidad | Contenedor Grafana (OSS) |

**Infraestructura de despliegue** (no es un componente lógico de A4, sino lo que materializa el conjunto):

| | |
|---|---|
| Orquestación | Docker Compose — red *bridge* interna, límites de memoria/CPU por servicio |

Esta tabla es el punto de cierre de la Fase II: consolida las decisiones arquitectónicas y tecnológicas definidas en A3-A5, dejando su implementación (librerías concretas, puertos, estructuras de código, configuración de JetStream) para la Fase III.

## Referencias

[6] G. Hohpe y B. Woolf, *Enterprise Integration Patterns: Designing, Building, and Deploying Messaging Solutions*. Boston, MA: Addison-Wesley, 2003.

[26] E. Gamma, R. Helm, R. Johnson y J. Vlissides, *Design Patterns: Elements of Reusable Object-Oriented Software*. Boston, MA: Addison-Wesley, 1994.