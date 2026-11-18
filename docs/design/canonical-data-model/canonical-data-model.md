# A5. Diseño del Modelo de Datos Canónico

## 5.1. Alcance de la actividad

Esta actividad especifica el Modelo de Datos Canónico (MDC), que se define en 5.3, y lo que lo rodea: qué entrega cada adaptador, cómo se describe el mapeo de cada fuente y cómo queda el evento en InfluxDB. Sigue el patrón de modelo de datos canónico de Hohpe y Woolf [1]: un formato común, independiente de cada fuente, al que todas se traducen. La metodología lo plantea como la "especificación estructural del Modelo de Datos Canónico para resolver el acoplamiento semántico" (Sección VII.B).

Ya está fijado quién hace qué (A4, 4.4): el adaptador adquiere y decodifica, y el núcleo asigna el significado desde un archivo de mapeo por fuente. A5 lo vuelve concreto, con un ejemplo de punta a punta para cada protocolo (5.6), y evalúa la extensibilidad semántica del esquema, como pide la Sección V.B (5.7). Las métricas del pipeline no pasan por el MDC (A4, 4.8). Los registros, topics y variables reales de los simuladores se fijan en A8.

## 5.2. Lectura: lo que envía el adaptador

La lectura es lo que viaja del adaptador al núcleo por la interfaz común (A4, 4.4). Lleva una sola variable:

| Campo | Contenido | Lo completa |
|---|---|---|
| `fuente` | Identificador de la fuente, único en el prototipo (por ejemplo, `modbus-01`) | El adaptador, desde su configuración |
| `origen` | Clave de la variable en la fuente: tabla y dirección del registro en Modbus, topic y campo del payload en MQTT | El adaptador |
| `valor` | Número decodificado, todavía sin escala ni unidad | El adaptador |
| `timestamp` | Momento de la medición (5.3) | En Modbus, el adaptador al leer. En MQTT, el simulador en el payload |

Decodificar es distinto en cada protocolo. Modbus entrega registros de 16 bits sin nombre ni unidad [11], así que el adaptador sabe por su configuración qué registros leer y cómo interpretarlos (por ejemplo, un valor que ocupa dos registros). En MQTT, el contenido y el formato del payload los define la aplicación [13]. En el simulador es JSON, y el adaptador envía una lectura por cada campo de medición, con el timestamp del payload. El campo del timestamp no es una variable, así que no genera lectura. Los valores booleanos se envían como 0 y 1.

Una lectura por variable permite que el núcleo mapee o rechace cada una por separado: un campo desconocido no arrastra a los demás campos del mismo payload. Si el adaptador no puede decodificar un dato (falta un campo o el timestamp no respeta el formato declarado), no lo envía y lo cuenta como rechazado. Si lo inválido es el timestamp, afecta a todo el payload: se rechaza y se cuenta cada una de sus lecturas. En los ejemplos, la lectura y el evento se muestran en JSON, el formato previsto para la Fase III.

## 5.3. Modelo canónico: el evento

El MDC es el evento canónico que definen la tabla siguiente y las reglas de esta sección. Por la interfaz común entre los adaptadores y el núcleo entra la lectura (5.2), y el núcleo la convierte en el evento, que es lo que publica en la mensajería. El resto del documento trata de cómo se llega al evento (5.2 y 5.4), cómo se guarda (5.5) y qué admite (5.7). Sus campos son estos:

| Campo | Contenido | Sale de |
|---|---|---|
| `fuente` | Identificador de la fuente | La lectura, sin cambios |
| `activo` | Equipo al que pertenece la variable (por ejemplo, `horno-1`) | El mapeo |
| `variable` | Nombre canónico de la variable (por ejemplo, `temperatura`) | El mapeo |
| `unidad` | Unidad canónica de la variable | El mapeo |
| `valor` | Valor en la unidad canónica | La lectura, con la escala del mapeo |
| `timestamp` | Momento de la medición | La lectura, sin cambios |

Entre la lectura y el evento cambian dos cosas: el `origen`, propio de cada fuente, se reemplaza por el activo, la variable y la unidad, y el valor pasa a la unidad canónica. Así, después del núcleo no queda nada que dependa del protocolo.

**Valor:** es un número de punto flotante de 64 bits. Los estados discretos (en marcha o detenido, alarma activa o no) se representan con 0 y 1.

**Nombres:** la fuente, el activo y la variable se escriben solo con letras minúsculas sin tildes, dígitos, guion y guion bajo (`temperatura`, `horno-1`, `en_marcha`). Así una variable tiene una sola forma de escribirse, y los nombres pasan a InfluxDB y a los tableros sin caracteres que haya que escapar, como espacios, comas o signos igual [49].

**Unidades:** se usa el símbolo del Sistema Internacional (SI) [50], por ejemplo `°C` o `kPa`, y una unidad compuesta se escribe con punto medio en lugar de espacio (`N·m`). Las magnitudes adimensionales usan `1`, el símbolo de la unidad uno del SI [50], y por convención propia los estados discretos también. Una misma variable tiene la misma unidad en todas las fuentes: toda `temperatura` está en `°C`. Ahí está la unificación semántica: no alcanza con que todas las fuentes usen el mismo formato, también tienen que usar los mismos nombres y unidades.

**Timestamp:** es un entero con los nanosegundos transcurridos desde el 1 de enero de 1970 en UTC (tiempo Unix). Es la forma en que InfluxDB recibe el timestamp por defecto [49], así que la persistencia lo escribe sin convertirlo, y al estar todo en UTC las fuentes se comparan sin depender de la zona horaria de cada equipo. La precisión real es la del origen: en Modbus, la del reloj de la estación al leer, y en MQTT, la del payload (si trae milisegundos, el resto queda en cero). No se redondea a una precisión común, porque dos mediciones distintas de la misma variable podrían caer en el mismo instante y una pisaría a la otra (5.5). Si el origen repite el timestamp de una variable con otro valor, se conserva uno solo: es un límite que se declara.

El adaptador MQTT acepta el timestamp del payload en uno de dos formatos, declarado en su configuración: fecha y hora RFC 3339, que siempre incluye la diferencia con UTC [51], con hasta nueve decimales en los segundos, o tiempo Unix en una unidad fija (segundos, milisegundos o nanosegundos). En los dos casos lo convierte a nanosegundos en UTC. La conversión no depende del momento en que llega el mensaje: una copia del mismo mensaje produce el mismo timestamp, que es lo que necesita la deduplicación (A4, 4.6). Un timestamp que no respeta el formato no se adivina, porque suponer una zona horaria podría correr el dato varias horas: se rechazan y se cuentan las lecturas de ese payload (5.2). Si una fuente no manda timestamp, su configuración lo declara y el adaptador lo pone al recibir, con el límite que A4 declara: una reentrega puede duplicar ese dato (A4, 4.4). Que todos los contenedores compartan el reloj de la estación es una simplificación del laboratorio (A4, 4.8).

**Identidad:** la fuente, el activo, la variable y el timestamp identifican un evento. Ninguno de los cuatro cambia después del núcleo, así que una copia del evento es reconocible como el mismo dato (5.5).

## 5.4. Archivo de mapeo por fuente

Cada fuente tiene un archivo de mapeo en YAML, un formato legible que admite comentarios, y el núcleo lo carga al arrancar. El archivo nombra la fuente y tiene una entrada por variable:

| Campo de la entrada | Contenido |
|---|---|
| `origen` | Clave de la variable en la fuente, igual a la que envía el adaptador |
| `activo`, `variable`, `unidad` | Los valores canónicos que se asignan al evento |
| `factor`, `desplazamiento` | La escala: el valor de la lectura se multiplica por el factor y se le suma el desplazamiento |

La escala lineal cubre los casos de los ejemplos (5.6): registros que guardan un valor multiplicado por una potencia de diez y cambios de unidad como de bar a kPa. Las conversiones no lineales quedan fuera (5.7).

Si la fuente no tiene archivo o el origen no tiene entrada, la lectura es un rechazo definitivo (A4, 4.4). Una variable que aparece en la fuente sin estar mapeada no entra con un nombre inventado: se ve en el contador de rechazos hasta que alguien la mapea.

Al arrancar, el núcleo verifica tres cosas en los archivos:

- **Un origen por variable:** dentro de una fuente, cada par de activo y variable sale de un solo origen. Si no, dos datos distintos escribirían el mismo punto.
- **Una entrada por origen:** un mismo origen no aparece dos veces en una fuente. Si no, una lectura tendría dos eventos posibles.
- **Una unidad por variable:** una misma variable tiene la misma unidad en todos los archivos.

Si alguna falla, el núcleo no arranca e informa por qué. Así la regla de unidades de 5.3 no depende solo del cuidado de quien escribe el mapeo. Cambiar un mapeo no obliga a recompilar el núcleo, pero sí a reiniciarlo, porque lo lee al arrancar.

## 5.5. Representación en InfluxDB

Cada evento es un punto de una única medición, `telemetria`. La fuente, el activo, la variable y la unidad van como etiquetas, el valor como único campo (`valor`) y el timestamp como tiempo del punto.

**Etiquetas y no mediciones:** InfluxDB indexa las etiquetas y no los campos, y recomienda guardar en etiquetas los datos por los que se filtra o agrupa, no en los nombres de las mediciones [52]. Los tableros filtran por activo y variable. Una fuente nueva agrega valores de etiquetas, no mediciones nuevas, y por eso los tableros la muestran sin cambios (A4, 4.4).

**Duplicados:** InfluxDB identifica un punto por su medición, sus etiquetas y su timestamp, y un punto que repite los tres se combina con el existente [42]. La identidad del evento (5.3) está entera en las etiquetas y el tiempo, así que una reentrega cae sobre el mismo punto. La unidad también es etiqueta, pero no cambia la identidad, porque cada variable tiene una sola (5.4). Si alguna vez se cambia la unidad de una variable en el mapeo, los datos nuevos quedan en una serie distinta de los anteriores.

**Cantidad de series:** cada combinación de fuente, activo y variable es una serie, y la unidad no suma series. El total es, como máximo, la cantidad de fuentes por la de activos por la de variables. La cantidad de series es una de las causas principales del uso de memoria de InfluxDB [52], y la prueba de viabilidad de A4 midió InfluxDB con 1000 series en una medición con estas mismas etiquetas, salvo la unidad: 2 fuentes, 50 equipos y 10 variables por equipo, un supuesto propio de la prueba (A4, 4.7). Mientras el prototipo no pase de 1000 series y los mapeos no cambien, el esquema queda dentro de la cardinalidad ensayada en A4. Eso no respalda cualquier carga: el uso de memoria del prototipo lo mide A13.

Las métricas del pipeline van en mediciones aparte, que se definen en A10.

## 5.6. Ejemplos de punta a punta

Los valores son ilustrativos. Los dos ejemplos ocurren el 16/11/2026 a las 12:00 UTC (`1794830400` segundos en tiempo Unix).

**Modbus TCP:** el simulador guarda la temperatura de un horno multiplicada por 10 en un registro de retención.

| Paso | Contenido |
|---|---|
| Dato crudo | Registro de retención 0 de la fuente `modbus-01`: `235` (16 bits, sin nombre ni unidad) |
| Lectura | `{"fuente":"modbus-01","origen":"holding:0","valor":235,"timestamp":1794830400000000000}`. El timestamp lo pone el adaptador al leer |
| Entrada del mapeo | `origen: holding:0`, `activo: horno-1`, `variable: temperatura`, `unidad: °C`, `factor: 0.1`, `desplazamiento: 0` |
| Evento canónico | `{"fuente":"modbus-01","activo":"horno-1","variable":"temperatura","unidad":"°C","valor":23.5,"timestamp":1794830400000000000}` |
| Punto en InfluxDB | `telemetria,activo=horno-1,fuente=modbus-01,unidad=°C,variable=temperatura valor=23.5 1794830400000000000` |

**MQTT 5.0:** el simulador publica la presión de un compresor en bar, con la hora local de Argentina.

| Paso | Contenido |
|---|---|
| Dato crudo | Topic `planta/linea1/compresor-2`, payload `{"ts":"2026-11-16T09:00:00.250-03:00","presion_bar":1.25,"en_marcha":true}` |
| Lectura | `{"fuente":"mqtt-01","origen":"planta/linea1/compresor-2:presion_bar","valor":1.25,"timestamp":1794830400250000000}`. El adaptador convirtió el timestamp a nanosegundos en UTC |
| Entrada del mapeo | `origen: planta/linea1/compresor-2:presion_bar`, `activo: compresor-2`, `variable: presion`, `unidad: kPa`, `factor: 100`, `desplazamiento: 0` |
| Evento canónico | `{"fuente":"mqtt-01","activo":"compresor-2","variable":"presion","unidad":"kPa","valor":125,"timestamp":1794830400250000000}` |
| Punto en InfluxDB | `telemetria,activo=compresor-2,fuente=mqtt-01,unidad=kPa,variable=presion valor=125 1794830400250000000` |

Del mismo payload, el adaptador envía `en_marcha` como otra lectura, con valor 1 y el mismo timestamp, y el mapeo la lleva a la variable `en_marcha` con unidad `1`. Las dos fuentes llegan a InfluxDB con la misma forma: lo que distinguía a cada protocolo (la dirección del registro, el topic, la escala, la zona horaria) quedó resuelto antes de salir del núcleo.

## 5.7. Extensibilidad semántica del esquema

El anteproyecto admite fuentes nuevas sin modificar la lógica de procesamiento "en la medida en que su semántica sea representable dentro del esquema canónico", y fija que esa extensibilidad "se evaluará como parte del diseño del Modelo de Datos Canónico en la Fase II del proyecto (A5)" (Sección V.B). El criterio sale del modelo (5.3): una fuente entra sin cambiar el esquema del evento si cada dato que aporta se puede expresar como un número, en una unidad, de una variable de un activo, en un instante.

| Fuente o dato nuevo | Qué hay que cambiar | Por qué |
|---|---|---|
| Otro equipo Modbus TCP o MQTT con variables numéricas | Otra instancia del adaptador existente con su configuración, un mapeo y el archivo de Compose | Es el mismo caso que las fuentes del prototipo |
| Una fuente de otro protocolo con variables numéricas, como OPC UA (A2) | Su adaptador, su mapeo y el archivo de Compose | El adaptador decodifica y entrega lecturas como las de 5.2 |
| Valores en otra unidad con conversión lineal (°F, psi, bar) | El mapeo | Lo resuelven el factor y el desplazamiento |
| Estados discretos (en marcha, alarma activa) | El mapeo | Se representan con 0 y 1 |
| Conversiones no lineales o que combinan variables (un caudal calculado desde una presión diferencial) | El núcleo, no el esquema | El mapeo solo describe una escala lineal |
| La calidad o el estado de cada medición, si la fuente la informa | El esquema | El evento no tiene dónde llevarla: hoy se pierde |
| Texto (un código de receta, un número de lote) | El esquema | El valor es solo numérico |
| Arreglos o formas de onda (una vibración muestreada) | El esquema | Si se conocen el instante inicial y el período, cada muestra entra como un evento. Lo que no entra es el arreglo como unidad, con su estructura y sus metadatos |
| Eventos con estructura (una alarma con mensaje, severidad y reconocimiento) | El esquema | No son una variable con un valor |

Las cuatro primeras filas entran sin tocar el núcleo, la persistencia ni los tableros. La quinta es un límite frente a lo que pide la Sección V.B: una conversión no lineal da un dato representable en el esquema, pero en el prototipo requiere ampliar el núcleo, porque el mapeo solo admite escala lineal. Cambiar el esquema, en cambio, toca el núcleo y la persistencia, y en general también los tableros, que es justamente lo que la propuesta busca evitar (Sección II). Los casos que no entran son límites del esquema elegido, no de las fuentes del prototipo, que solo producen variables numéricas. Un esquema más general (por ejemplo, un valor que admita cualquier tipo) no resolvería el problema: lo trasladaría a la persistencia y a los tableros, que tendrían que interpretar cada tipo. El esquema cubre lo que pide el Alcance, la visualización de "las variables de proceso normalizadas" (Sección VIII.A), y lo que queda afuera se declara.

A11 comprueba la segunda fila: con el pipeline funcionando con una sola fuente, se suma la otra y el historial de cambios muestra que no se tocaron el núcleo, la persistencia ni los tableros.

## 5.8. Síntesis y relación con las actividades siguientes

| Decisión de A5 | Continúa en |
|---|---|
| Lectura con fuente, origen, valor y timestamp, una por variable | A8 |
| Evento canónico (el MDC) con activo, variable y unidad, nombres con un alfabeto fijo, unidades del SI y valor numérico | A9 |
| Timestamp en nanosegundos UTC, fijado una vez y sin redondeo, y su normalización en el adaptador MQTT | A8, A12 |
| Mapeo por fuente con escala lineal, verificado al arrancar | A9, A11 |
| Una medición con etiquetas, dentro de la cardinalidad ensayada en A4 | A10, A13 |
| El esquema admite variables numéricas escalares, y lo demás se declara fuera | A11 |

## Referencias

[1] G. Hohpe y B. Woolf, Enterprise Integration Patterns: Designing, Building, and Deploying Messaging Solutions. Boston, MA: Addison-Wesley, 2003.

[11] Modbus Organization, Inc., "MODBUS Application Protocol Specification V1.1b3," abr. 2012. [En línea]. Disponible en: https://www.modbus.org/file/secure/modbusprotocolspecification.pdf

[13] OASIS, "MQTT Version 5.0. OASIS Standard," 07 mar. 2019. [En línea]. Disponible en: https://docs.oasis-open.org/mqtt/mqtt/v5.0/mqtt-v5.0.html

[42] InfluxData, "Frequently asked questions: How does InfluxDB handle duplicate points?," InfluxDB OSS v1 Documentation, consultada en nov. 2026. [En línea]. Disponible en: https://docs.influxdata.com/influxdb/v1/troubleshooting/frequently-asked-questions/

[49] InfluxData, "InfluxDB line protocol reference," InfluxDB OSS v1 Documentation, consultada en nov. 2026. [En línea]. Disponible en: https://docs.influxdata.com/influxdb/v1/write_protocols/line_protocol_reference/

[50] Bureau International des Poids et Mesures, "The International System of Units (SI)," 9.ª ed., 2019, consultada en nov. 2026. [En línea]. Disponible en: https://www.bipm.org/en/publications/si-brochure

[51] G. Klyne y C. Newman, "Date and Time on the Internet: Timestamps," RFC 3339, IETF, jul. 2002. [En línea]. Disponible en: https://www.rfc-editor.org/rfc/rfc3339

[52] InfluxData, "InfluxDB schema design and data layout," InfluxDB OSS v1 Documentation, consultada en nov. 2026. [En línea]. Disponible en: https://docs.influxdata.com/influxdb/v1/concepts/schema_and_data_layout/
