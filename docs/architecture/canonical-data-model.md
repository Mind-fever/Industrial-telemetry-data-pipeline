# A5 — Especificación Estructural del Modelo de Datos Canónico

## 5.1. Objetivo y requisitos del modelo

El Modelo de Datos Canónico debe representar de manera uniforme la telemetría proveniente de las dos fuentes heterogéneas definidas en A2 (Modbus TCP y MQTT), de modo que ningún componente posterior al Procesador Central (NATS/JetStream, Módulo de persistencia, InfluxDB, Grafana) necesite depender del protocolo de origen para su procesamiento funcional normal. El protocolo de origen se conserva en el modelo (`protocol_origin`, ver 5.2 y 5.6), pero exclusivamente para trazabilidad — no es información que la lógica de negocio del pipeline consulte para funcionar.

Esta actividad no diseña un patrón nuevo, sino que instancia el patrón *Canonical Data Model* catalogado por Hohpe y Woolf [6]: definir un formato de datos independiente de cualquier sistema de origen específico, de modo que cada fuente se traduzca a ese formato una sola vez, en lugar de que cada componente posterior deba conocer el formato de cada fuente. El aporte propio de A5 es la instancia concreta de ese patrón para este proyecto — los siete campos de 5.2 y las reglas de transformación de 5.4 — no el patrón en sí.

Esto opera como la respuesta directa a la brecha identificada en A1.2: ninguno de los cuatro antecedentes relevados impone una unificación semántica formal — Node-RED delega la estructura a `msg.payload` sin esquema, eKuiper unifica a nivel de regla individual, y el esquema `Measure` de Dellisanti es específico de su caso de uso LoRa. El requisito no es solo *técnico* (que el pipeline funcione con dos fuentes), sino *demostrativo*: el modelo debe evidenciar que resuelve unificación semántica y no una simple traducción de formato.

Todo lo que sigue es una **propuesta de diseño**, no un resultado validado — su comportamiento real se verifica recién en la Fase IV (validación experimental).

## 5.2. Información que debe representar

Se definen siete campos mínimos para el registro canónico, cada uno justificado por una necesidad concreta identificada en A2 o A4:

| Campo | Descripción | Origen del requisito |
|---|---|---|
| `source_id` | Identificador lógico de la fuente/dispositivo que originó la medición | Necesario para separar la telemetría de dos o más dispositivos en el mismo pipeline (Alcance: dos fuentes heterogéneas) |
| `variable` | Nombre semántico de la variable medida (p. ej. `temperature`), independiente del nombre que use el protocolo de origen | Núcleo de la unificación semántica — el mismo nombre debe usarse sin importar si el dato vino de un registro Modbus o de una clave JSON de MQTT |
| `value` | Valor numérico de la medición, ya interpretado y escalado | Requiere que Modbus (valores crudos) y MQTT (valores ya en unidades físicas) converjan a la misma representación |
| `unit` | Unidad física estandarizada (p. ej. `°C`). **Campo opcional**: si la fuente no la declara y no hay una unidad por defecto configurada para ese origen, el campo queda ausente — nunca se infiere un valor no respaldado por configuración (ver 5.4) | Modbus no transporta unidad; MQTT puede declararla con un nombre distinto (`C` vs. `°C`) — ambos casos requieren normalización |
| `timestamp` | Regla general: tiempo de origen si la fuente lo provee de forma válida; en su ausencia, tiempo de adquisición/ingesta. Modbus, al no transportar marca de tiempo en el protocolo, cae siempre en el segundo caso (ver 5.4) | Ninguno de los dos protocolos garantiza un timestamp de origen confiable en todos los casos |
| `protocol_origin` | Protocolo del que provino el dato (`modbus-tcp` \| `mqtt`) | Trazabilidad (5.6) — nunca se usa para la lógica de negocio posterior |
| `source_metadata` | Información específica del protocolo de origen, aislada del resto del modelo | Conserva contexto de depuración sin acoplar los componentes posteriores al protocolo original |

Los primeros cinco campos (`source_id` a `timestamp`) constituyen el núcleo semántico del modelo. Los dos últimos son estrictamente de trazabilidad y transporte (ver 5.6). Esta es una definición **estructural** — qué información existe y qué significa cada campo — no una implementación: tipos concretos, serialización y validación de código quedan para Fase III (5.7).

### 5.2.1. Contrato de entrada lógico común al Procesador Central

Antes de completarse el Modelo Canónico, el dato de cada fuente adopta un **registro de intercambio crudo** — la "interfaz de intercambio común" que el propio Alcance del Trabajo exige para los adaptadores. Este registro es distinto del Modelo Canónico: es solo un sobre mínimo que permite al Procesador Central recibir de manera uniforme datos que siguen siendo, en su contenido, completamente heterogéneos. Es un contrato *lógico* — el mismo conjunto de campos en ambos casos —, no necesariamente un objeto que todas las fuentes entregan de la misma forma física: según A4, para Modbus el Adaptador lo construye explícitamente antes de publicar a NATS; para MQTT, al no existir un adaptador propio (el bridge nativo de NATS resuelve solo el transporte, A4.2), es el propio Procesador Central quien lo construye inmediatamente al recibir el payload traducido por el bridge, antes de aplicar la regla de transformación de 5.4. Esta es una excepción de arquitectura, no una inconsistencia del contrato: el contrato en sí (los cuatro campos de la tabla siguiente) es el mismo; lo que cambia es qué componente lo materializa.

| Campo del sobre | Contenido |
|---|---|
| `source_id` | Igual que en el modelo canónico — el adaptador ya lo conoce |
| `protocol_origin` | Constante conocida por cada adaptador (`"modbus-tcp"` o `"mqtt"`) |
| `ingestion_timestamp` | Instante en que el adaptador capturó o recibió el dato |
| `raw_payload` | Los datos exactamente como los entregó la fuente — registro Modbus crudo, o payload JSON de MQTT sin modificar |

El objetivo de este sobre **no** es hacer que Modbus y MQTT luzcan parecidos antes del Procesador Central — la heterogeneidad de cada fuente se preserva intacta dentro de `raw_payload`. Lo único uniforme es el envoltorio que la transporta, no su contenido. La unificación semántica ocurre en un único punto controlado (el Procesador Central, 5.4), y no se reparte entre los adaptadores — es la misma decisión que evita repetir el problema que A1.2 encontró en eKuiper (unificación dispersa a nivel de regla individual, no de plataforma).

## 5.3. Representación de las fuentes heterogéneas

**Modbus TCP** define varios tipos de registros y funciones [11]; los registros que utilizará el prototipo (registros *holding*, leídos por *polling*) contienen valores numéricos sin semántica de dominio explícita. Un registro no contiene ninguna información sobre qué variable representa, en qué unidad está expresado, ni cuándo fue medido — todo ese significado existe solo en el conocimiento de dominio de quien configura el dispositivo, no en el protocolo. Esto tiene una consecuencia directa para el diseño: la interpretación semántica del dato Modbus no puede delegarse en ningún mecanismo automático, tiene que estar codificada explícitamente como una tabla de mapeo mantenida por el Adaptador (dirección de registro → variable, unidad, factor de escala).

**MQTT**, en cambio, transporta un payload con cierta estructura propia — típicamente JSON con nombres de campo definidos por quien programó la fuente — pero esa estructura no está estandarizada por el protocolo en sí [13]: cada fuente puede nombrar sus campos y unidades de manera arbitraria. El problema no es la ausencia total de estructura (como en Modbus) sino la falta de una estructura *común* entre fuentes.

En ambos casos, el objetivo de 5.4 no es preservar el formato original dentro del modelo canónico, sino extraer la información semánticamente equivalente — la misma variable física, expresada de dos maneras completamente distintas — y representarla mediante los mismos siete campos de 5.2.

## 5.4. Reglas de transformación

### Modbus TCP → Adaptador Modbus → Modelo Canónico

1. Identificar el registro consultado (dirección Modbus sondeada en el ciclo de *polling*).
2. Interpretar el valor crudo aplicando la tabla de mapeo configurada del Adaptador (dirección → variable, unidad, factor de escala).
3. Aplicar el factor de escala para obtener el valor en unidades físicas (p. ej., valor crudo 235 con factor 0,1 → 23,5).
4. Asignar `timestamp`: Modbus no transporta marca de tiempo de origen, por lo que se usa el instante de la lectura (momento del *polling*) como timestamp del registro canónico. Esta es una decisión de diseño explícita, no un valor faltante — para esta fuente, el timestamp es siempre de ingesta.
5. Completar `source_metadata` con la dirección de registro y el identificador de esclavo Modbus, y `protocol_origin = "modbus-tcp"`.
6. Emitir el registro canónico completo hacia el stream canónico de NATS/JetStream (A4.2, A4.4) — distinto de los subjects de datos crudos por los que entró la telemetría antes de esta transformación.

### MQTT → Ingesta mediante bridge nativo de NATS → Procesador Central → Modelo Canónico

1. Recibir el payload recibido a través del bridge MQTT nativo de NATS (A4) y construir el registro de intercambio crudo (5.2.1) — la representación exacta con la que ese payload llega (formato de codificación, envoltorio de transporte) es un detalle de A4/Fase III que A5 no da por sentado; a este nivel alcanza con que el contenido original del payload quede disponible dentro de `raw_payload`, sin modificar.
2. Extraer los campos relevantes del payload (valor y, si está presente, unidad).
3. Normalizar el nombre de la variable y la unidad mediante un mapa de traducción por fuente (p. ej. `"temp"` → `variable: "temperature"`, `"C"` → `unit: "°C"`).
4. Asignar `timestamp`: se usa el de origen si el payload lo incluye y es válido; si no, el instante de recepción. En ambos casos el valor se normaliza a un único formato (UTC, precisión de milisegundo) antes de completar el registro — MQTT no impone un formato de timestamp único, así que esa normalización es responsabilidad explícita del Procesador Central, no un supuesto implícito.
5. Completar `source_metadata` con el tópico MQTT original (antes de su traducción a subject NATS), y `protocol_origin = "mqtt"`.
6. Emitir el mismo registro canónico hacia el stream canónico de NATS/JetStream (A4.2, A4.4) — distinto de los subjects de datos crudos por los que entró originalmente vía el bridge.

### Correspondencia campo por campo y tratamiento de ausencias

| Campo canónico | Origen en Modbus | Transformación en Modbus | Origen en MQTT | Transformación en MQTT | Si la fuente no lo provee |
|---|---|---|---|---|---|
| `source_id` | Configurado en el Adaptador | Asignado, no derivado del protocolo | Configurado en el emulador / tópico | Asignado o derivado del tópico | Campo obligatorio — sin identificador, el registro se descarta |
| `variable` | Dirección de registro | Traducción vía tabla de mapeo | Nombre de clave del payload | Traducción vía mapa de nombres | Obligatorio — si la dirección/clave no está mapeada, se descarta y se registra como error de mapeo; nunca se infiere |
| `value` | Registro numérico crudo | Escalado por factor de conversión | Valor numérico del payload | Conversión de tipo si llega como texto | Obligatorio — sin valor no hay medición que representar |
| `unit` | No existe en el protocolo | Asignada desde la tabla de mapeo | Puede existir en el payload, o no | Normalización de nombre si está presente; si no, unidad por defecto documentada para esa fuente | Si no hay unidad declarada ni default configurado, el campo se marca explícitamente ausente — no se asume un valor |
| `timestamp` | No existe en el protocolo | Instante de *polling* (ingesta) | Puede existir en el payload | Se usa si es válido; si no, instante de recepción | Nunca queda ausente — siempre resuelve a timestamp de origen o de ingesta |
| `protocol_origin` | N/A | Constante conocida por el Adaptador | N/A | Constante conocida por el canal de ingesta | Obligatorio y siempre disponible por diseño, no depende de la fuente |
| `source_metadata` | Dirección de registro + id de esclavo | Construcción directa | Tópico original | Construcción directa | Opcional — puede quedar vacío sin afectar el resto del modelo |

Esta tabla es la evidencia concreta de que el modelo resuelve unificación semántica y no una simple conversión de formato: el camino de Modbus no tiene ningún formato estructurado de origen, y aun así completa los mismos siete campos — la semántica se está inyectando activamente en cada paso, no traduciendo un formato a otro.

Conviene distinguir explícitamente tres estados del dato a lo largo del pipeline: el **dato crudo de origen** (5.3, específico de cada protocolo, transportado sin modificar dentro de `raw_payload`), el **dato canónico normalizado** (resultado de estas reglas, con los siete campos de 5.2) y el **dato persistido**. Este último no es un nuevo modelo semántico: es la misma estructura canónica representada en el formato que exija el repositorio de series temporales. Los detalles concretos de esa representación — nombres de *measurement*, políticas de retención, organización en *buckets* — no están decididos en esta actividad y se definen en Fase III.

## 5.5. Ejemplo de transformación

**Fuente Modbus** (registro *holding* 40001, mapeado por el Adaptador como sensor de temperatura, factor de escala 0,1):

> **Nota:** la dirección 40001 se usa aquí como notación documental convencional (offset 0 dentro del rango de *holding registers*, que tradicionalmente empieza en 40001). Las bibliotecas de cliente Modbus en Go suelen direccionar por offset puro (0, 1, 2…), y la correspondencia exacta debe verificarse contra la biblioteca específica que se use en Fase III — el concepto de la tabla de mapeo no cambia, solo la forma de expresar la dirección.

```text
Modbus: registro 40001 = 235
   → registro de intercambio crudo: source_id "modbus-node-01",
     protocol_origin "modbus-tcp", ingestion_timestamp <t_polling>,
     raw_payload { register: 40001, raw_value: 235 }
   → tabla de mapeo del Adaptador: 40001 → variable "temperature", unidad "°C", escala 0.1
   → value = 235 × 0.1 = 23.5

Registro canónico resultante:
  source_id: "modbus-node-01"
  variable: "temperature"
  value: 23.5
  unit: "°C"
  timestamp: <instante del polling>
  protocol_origin: "modbus-tcp"
  source_metadata: { register: 40001, slave_id: 1 }
```

**Fuente MQTT** (tópico `sensors/nodeA/temp`, payload `{"temp": 23.5, "unit": "C"}`):

```text
MQTT: {"temp": 23.5, "unit": "C"}
   → registro de intercambio crudo: source_id "mqtt-nodeA",
     protocol_origin "mqtt", ingestion_timestamp <t_recepcion>,
     raw_payload { temp: 23.5, unit: "C" }
   → mapa de traducción: "temp" → "temperature", "C" → "°C"

Registro canónico resultante:
  source_id: "mqtt-nodeA"
  variable: "temperature"
  value: 23.5
  unit: "°C"
  timestamp: <instante de recepción>
  protocol_origin: "mqtt"
  source_metadata: { original_topic: "sensors/nodeA/temp" }
```

Ambos registros son semánticamente equivalentes para cualquier componente posterior al Procesador Central — comparten el mismo contrato semántico, aunque no son literalmente idénticos, ya que `protocol_origin` y `source_metadata` difieren entre ambos por diseño (5.6)—: el Módulo de persistencia, InfluxDB y Grafana operan sobre `variable`, `value`, `unit` y `timestamp` sin ninguna rama de código condicional por protocolo de origen. Los campos son conceptuales — no representan un `struct` ni un tipo de Go; esa implementación concreta corresponde a Fase III.

## 5.6. Trazabilidad y desacoplamiento

Se conservan explícitamente para trazabilidad, pero aislados del núcleo semántico: `protocol_origin` y `source_metadata` (dirección de registro para Modbus; tópico original para MQTT). Estos campos permiten, ante una anomalía, rastrear una medición hasta su mecanismo de origen exacto — útil, por ejemplo, para diagnosticar si un valor fuera de rango proviene de un error de mapeo del Adaptador o de una condición real del proceso.

La distinción de diseño que sostiene el desacoplamiento es la siguiente: los cinco campos núcleo (`source_id` a `timestamp`) pertenecen al **dominio de la telemetría** — lo que la arquitectura necesita para cumplir su función, independientemente de cómo llegó el dato. `protocol_origin` y `source_metadata` pertenecen al **dominio del transporte** — información sobre *cómo* llegó el dato, relevante solo para depuración y auditoría. Ningún componente posterior al Procesador Central debería, en su lógica normal, necesitar leer `source_metadata`; si un futuro componente empezara a depender de ese campo para su funcionamiento, sería una señal de que el modelo canónico se está volviendo a acoplar al protocolo de origen — exactamente lo que este diseño busca evitar.

Esta separación es también lo que hace extensible al modelo: incorporar una tercera fuente (p. ej. OPC UA, previsto como extensión futura en A2) requeriría escribir una nueva regla de transformación como las de 5.4 y su propio adaptador específico, siempre que ese adaptador entregue el registro de intercambio crudo de 5.2.1 — sin requerir modificaciones en el Procesador Central ni en los componentes posteriores.

## 5.7. Relación con A4 y A6

A5 formaliza la estructura del dato que A4 dejó definida solo conceptualmente: A4 estableció *dónde* ocurre la transformación (en el Procesador Central) y *qué* interfaces conecta; A5 establece *qué campos* tiene el dato en cada tramo de ese recorrido y *en qué punto exacto* deja de ser un registro Modbus o un payload MQTT para convertirse en un registro canónico.

Este resultado alimenta directamente a A6: los diagramas de flujo de datos podrán marcar, en el mismo punto donde A4 ubicó al Procesador Central, la transición explícita entre las representaciones de origen (5.3), el registro de intercambio crudo (5.2.1) y el modelo canónico (5.2), usando los ejemplos de 5.5 como referencia concreta para las etiquetas del diagrama.

**Contrato que A5 deja definido para A4/A6:** cada fuente adopta el mismo contrato de entrada lógico (5.2.1) — materializado por el Adaptador en el caso de Modbus, y por el propio Procesador Central en el caso de MQTT —, preservando la heterogeneidad real de cada fuente; el Procesador Central transforma esos datos, mediante las reglas de 5.4, al Modelo de Datos Canónico (5.2); y el registro canónico resultante constituye el contrato de salida hacia el stream canónico de NATS/JetStream y, en última instancia, hacia la persistencia — sin que ningún componente posterior necesite depender del protocolo de origen para su procesamiento funcional normal.

La implementación concreta de esta estructura en Go (tipos, serialización, validación) queda fuera del alcance de A5 y corresponde a la Fase III del proyecto.

## Fuentes de información

[6] G. Hohpe y B. Woolf, *Enterprise Integration Patterns: Designing, Building, and Deploying Messaging Solutions*. Boston, MA: Addison-Wesley, 2003.

[11] Modbus Organization, Inc., "MODBUS Application Protocol Specification V1.1b3," Apr. 2012. [En línea]. Disponible en: https://www.modbus.org/file/secure/modbusprotocolspecification.pdf

[13] OASIS, "MQTT Version 5.0. OASIS Standard," 07 mar. 2019. [En línea]. Disponible en: https://docs.oasis-open.org/mqtt/mqtt/v5.0/os/mqtt-v5.0-os.html

Además: criterios de A1.1, brecha de A1.2, selección de protocolos de A2, arquitectura y componentes de A4, y la exigencia de "interfaz de intercambio común" para los adaptadores ya establecida en el Alcance del Trabajo.