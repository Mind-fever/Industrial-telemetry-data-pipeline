# Informe final (A14): índice detallado

Borrador del 02/12/2026, para aprobación de Santiago antes de mandarle a Román la versión corta (`indice-para-roman.md`). Todavía no se redacta ningún capítulo.

## Criterios

- **Índice fijo:** los quince capítulos, su orden y sus títulos son los del índice de la carrera. Las subsecciones son propuesta.
- **Lo aprobado se usa como está:** el anteproyecto y los entregables A1 a A6, A11 y A12 entran sin reescribirse. Solo se adapta lo mínimo para que encajen: numeración y referencias cruzadas, bibliografía unificada, tiempos verbales (lo que el anteproyecto decía "se hará" pasa a "se hizo") y los "Ajustes pendientes para el informe final". Se escribe de cero solo lo que no existe en ningún documento.
- **Tratamiento de cada subsección:** *tal cual* (sin más cambio que la numeración), *adaptada* (se dice qué se adapta) o *nueva*.
- **Texto del anteproyecto:** se usa la copia de trabajo (`Escritorio/school/TF_Martinez_Santiago - copia.docx`), no el PDF enviado (`docs/plan/`). Las secciones se mapearon desde el texto extraído del PDF (I a X, con sus apartados A a F). Comparados oración por oración el 02/12/2026, los dos textos difieren solo en los cinco errores que el PDF conserva (el orden de los porcentajes de LZDP, con Kafka y ZeroMQ invertidos; "validar empíricamente" en lugar de "identificar"; la frase de la "renuncia deliberada"; "buffering persistente" en lugar de "buffer acotado en memoria", las cuatro en IV.D; y la cita de Dellisanti, [3], sin relatores ni enlace), en el nombre de la portada (la copia ya lo tiene sin tildes), en dos enlaces de la bibliografía que el PDF corta con un guion de fin de línea y en la numeración de los títulos, que en la copia es automática. El resto del texto es idéntico, y las cinco correcciones caen en IV y X. El diagrama de Gantt se leyó de la tabla de la copia de trabajo (igual a la del Word original del 22/08/2026); las barras del PDF son gráficas y no se pudieron extraer como texto.
- **Actividades como identificadores:** A1 a A14 se definen en el capítulo 8 y se siguen usando para hablar del proceso. Las remisiones entre entregables ("A4, 4.5") pasan a número de sección del informe ("9.1.5"). Las remisiones al anteproyecto ("Sección VIII.A") pasan al capítulo que lo contiene ("6.1"), salvo en las citas textuales (ver choque 12).

### Correspondencia de numeración

| Origen | Pasa a |
|---|---|
| Anteproyecto I y II | 1.1 y 1.2 |
| Anteproyecto III.A, III.B, III.C | 5.1, 5.2, 5.3 |
| Anteproyecto IV (Antecedentes) | No entra: la reemplaza A1 en el capítulo 3 (decisión 1) |
| Anteproyecto V.A a V.D | 4.1 a 4.4 |
| Anteproyecto VI | 2.1 |
| Anteproyecto VII.A, VII.B, VII.C | 7.1, 7.2, 7.3 |
| Anteproyecto VIII.A, VIII.B | 6.1, 6.2 |
| Anteproyecto IX.A, IX.B | 8.1, 8.2 |
| Anteproyecto X (Bibliografía) | 15, unificada |
| A1, secciones 1, 2.1, 2.2, 2.3, 2.4 | 3.1, 3.2, 3.3, 3.4, 3.5 |
| A2, 2.1 a 2.3 | 2.2.1 a 2.2.3 |
| A3, 3.1 a 3.8 | 2.3.1 a 2.3.8 |
| A4, 4.1 a 4.9 | 9.1.1 a 9.1.9 |
| A5, 5.1 a 5.8 | 9.2.1 a 9.2.8 |
| A6, 6.1 a 6.7 | 9.3.1 a 9.3.7 |
| A7 a A10 (README) | 9.4 |
| A11, 11.1 a 11.7 | 10.1.1 a 10.1.7 |
| A12, 12.1 a 12.8 | 10.2.1 a 10.2.8 |
| A13, 13.1 a 13.7 | 10.3.1 a 10.3.7 |

## Capítulo 1. Introducción y descripción del problema

| Subsección | Fuente | Tratamiento |
|---|---|---|
| 1.1 Descripción del problema | Anteproyecto, I | Tal cual. Cierra con la pregunta de investigación, que el capítulo 11 responde. |
| 1.2 Propuesta de solución | Anteproyecto, II | Adaptada: tiempos verbales ("implementará", "tratará", "será construido" pasan a pasado o presente). |
| 1.3 Organización del informe | Nueva | Un párrafo con qué trata cada capítulo y dónde está la evidencia (capítulo 13). |

**Extensión:** unas 1.100 palabras (I tiene 599 y II, 317), unas 3 páginas.

## Capítulo 2. Contexto y Marco Teórico

| Subsección | Fuente | Tratamiento |
|---|---|---|
| 2.1 Marco teórico | Anteproyecto, VI (los tres ejes) | Adaptada: tiempo verbal ("se emplearán diagramas"); la atribución de las seis etapas a Reis y Housley queda como choque 4. |
| 2.2 Protocolos industriales | A2 completo | Adaptada: 2.2.1 Alcance del relevamiento (A2, 2.1, "esta actividad" pasa a "esta sección"), 2.2.2 Detalle por protocolo (A2, 2.2, A a E, tal cual), 2.2.3 Selección para el módulo de simulación (A2, 2.3: remisiones y el supuesto de carga, que "se fija en Fase III" y quedó fijado en 9.4.2). |
| 2.3 Selección del stack tecnológico | A3 completo | Adaptada: 2.3.1 a 2.3.8 con los mismos títulos de A3 (metodología, mensajería, series temporales, lenguaje, contenerización, observabilidad, broker MQTT y stack final). Se aplica el ajuste pendiente de 3.2 (cita de VIII.A completa: "fallas lógicas y cortes temporales del servicio de base de datos"). Las cinco matrices y la sensibilidad, tal cual. |

**Delimitación:** el capítulo 2 da los conceptos (anteproyecto, VI) y las dos elecciones que encuadran el trabajo: qué protocolos se simulan (A2) y con qué tecnologías se construye (A3). No describe ni valora antecedentes: Node-RED, eKuiper, NiFi y los trabajos académicos son del capítulo 3. Las remisiones de A2 y A3 a A1 ("A1.1" y "A1.2") pasan a "3.1" y "3.2": son remisiones hacia adelante, porque el capítulo 3 viene después. Kafka, RabbitMQ y TimescaleDB aparecen en el capítulo 2 como candidatos de la selección, no como antecedentes, igual que en A3.

**Extensión:** unas 4.300 palabras sin referencias (VI, 829; A2, unas 1.100; A3, unas 2.400), unas 12 páginas con las tablas.

## Capítulo 3. Antecedentes y Estado del Arte

Sale de A1. La Sección IV del anteproyecto no entra: A1 es su versión revisada y aprobada (los mismos cinco antecedentes, más NiFi/MiNiFi, con la escala y la matriz), y repetirla duplicaría el capítulo con afirmaciones que A1 ya corrigió (decisión 1).

| Subsección | Fuente | Tratamiento |
|---|---|---|
| 3.1 Criterios de análisis | A1, 1 | Adaptada: "(A1.1)" fuera del título; "la propuesta de proyecto (Sección VI)" pasa a "2.1". |
| 3.2 Selección de las fuentes y metodología del análisis | A1, 2.1 | Adaptada con el ajuste pendiente de Román: un párrafo nuevo sobre cómo se localizaron las fuentes, con el mismo nivel de detalle para todas y sin inventar términos (búsqueda de abril y mayo de 2026 en ScienceDirect, arXiv, el repositorio de tesis del Politecnico di Torino y documentación oficial; NiFi/MiNiFi sumado durante A1; búsqueda complementaria de octubre de 2026 con los cuatro términos registrados). El Grupo 1 suma los antecedentes nuevos y "seis fuentes" pasa a "nueve" (u "ocho" sin Wong). |
| 3.3 Matriz comparativa | A1, 2.2 | Adaptada: tres columnas nuevas en el Grupo 1 (Rosa-Bilbao, Habib y Wong), con las valoraciones ya hechas el 27/10/2026 (registradas en `.claude/historial-fase1.md`). Pasa a ser la Tabla 3.1. |
| 3.4 Detalle por antecedente | A1, 2.3 | Adaptada: A a D tal cual (Node-RED, eKuiper, Dellisanti, NiFi/MiNiFi); entradas nuevas E Rosa-Bilbao, F Habib y G Wong, redactadas de cero desde las valoraciones registradas y verificadas contra los artículos; LZDP y Zerrow pasan de E y F a H e I, y se corrigen sus remisiones internas ("2.3.F"). |
| 3.5 Síntesis de la brecha | A1, 2.4 | Adaptada: se suman los tres antecedentes nuevos (ninguno llega a *Cumple* en MDC, la brecha se mantiene) y una frase de transición hacia 9.2 y 10.1 (ajuste pendiente: conectar la brecha con el MDC y su validación). Conclusiones acotadas al conjunto revisado, como ya está. |

**Numeración:** los antecedentes nuevos entran en el Grupo 1, después de NiFi/MiNiFi, en el orden Rosa-Bilbao, Habib y Wong, y toman los números [41] a [43] (tabla de la bibliografía). Como A4, 4.7 ya cita los tres, entran a la bibliografía aunque no se sumen a A1: lo que cambia es dónde aparecen por primera vez y su número.

**Extensión:** unas 6.200 palabras (A1, unas 5.250 sin referencias, más unas 900 nuevas), unas 16 páginas. Es el capítulo más largo después del 9.

## Capítulo 4. Justificación

| Subsección | Fuente | Tratamiento |
|---|---|---|
| 4.1 Justificación práctica | Anteproyecto, V.A | Adaptada: tiempo verbal ("serán caracterizados empíricamente"). |
| 4.2 Justificación técnica | Anteproyecto, V.B | Adaptada: "se evaluará como parte del diseño del Modelo de Datos Canónico en la Fase II del proyecto (A5)" pasa a pasado con remisión a 9.2.7; "permitirá evaluar la resiliencia" con remisión a 10.2. |
| 4.3 Justificación académica | Anteproyecto, V.C | Tal cual. |
| 4.4 Justificación social | Anteproyecto, V.D | Tal cual. |

**Extensión:** unas 600 palabras, menos de 2 páginas.

## Capítulo 5. Objetivos y metas

| Subsección | Fuente | Tratamiento |
|---|---|---|
| 5.1 Objetivo general | Anteproyecto, III.A | Tal cual. |
| 5.2 Objetivos específicos | Anteproyecto, III.B | Tal cual. |
| 5.3 Metas evaluables | Anteproyecto, III.C (Hitos 1 a 4) | Tal cual. Dónde se cumple cada hito va en el capítulo 11, no acá. |

**Extensión:** unas 300 palabras, 1 página.

## Capítulo 6. Alcance

| Subsección | Fuente | Tratamiento |
|---|---|---|
| 6.1 Elementos incluidos en el desarrollo | Anteproyecto, VIII.A | Adaptada: tiempos verbales ("generarán", "extraerá", "será definida a partir del relevamiento previsto en la Fase I", que pasa a pasado con remisión a 2.2.3). |
| 6.2 Elementos excluidos del proyecto | Anteproyecto, VIII.B | Adaptada: tiempos verbales ("se realizará exclusivamente sobre datos simulados", "no será diseñado ni evaluado", "No se implementarán", "se realizará directamente"). |

**Extensión:** unas 1.100 palabras, 3 páginas.

## Capítulo 7. Metodología

| Subsección | Fuente | Tratamiento |
|---|---|---|
| 7.1 Enfoque metodológico general | Anteproyecto, VII.A | Tal cual (el benchmarking queda como choque 6). |
| 7.2 Proceso de desarrollo del sistema | Anteproyecto, VII.B (cuatro fases y sus actividades) | Tal cual (los tipos de falla de la Fase IV quedan como choque 5). |
| 7.3 Gestión del proyecto | Anteproyecto, VII.C | Tal cual. |
| 7.4 Revisión y aprobación de los entregables | Nueva, opcional (decisión 6) | Cómo se cerró cada actividad: entregable revisado por el director, verificación de cada afirmación contra la fuente primaria y, si Santiago lo decide, la revisión asistida por herramientas de IA. Fuente: las fechas de aprobación del capítulo 8. |

**Extensión:** unas 600 palabras, más unas 200 si entra 7.4. Unas 2 páginas.

## Capítulo 8. Plan de trabajo y cronograma

| Subsección | Fuente | Tratamiento |
|---|---|---|
| 8.1 Actividades del plan de trabajo | Anteproyecto, IX.A (A1 a A14 por fase) | Tal cual. |
| 8.2 Cronograma planificado | Anteproyecto, IX.B (Gantt de 25 semanas y el párrafo de los solapamientos) | Adaptada: el Gantt pasa a Figura 8.1; "A1–A14", "A4–A6" y "A11–A13" con "a" (choque 1). |
| 8.3 Cronograma real | Nueva | Tabla 8.1: semanas planificadas frente a las fechas reales de cierre y de aprobación de cada actividad, y la semana real que les corresponde. |
| 8.4 Desvíos y su efecto | Nueva | Un párrafo por desvío, sin justificar más de lo que consta. |

**Datos para la Tabla 8.1.** La semana 1 se toma como la del envío del anteproyecto (25/08/2026), porque el anteproyecto no fija fecha de inicio (decisión 7). Con esa base, la semana 25 termina el 15/02/2027. Las fechas reales salen de CLAUDE.md y de los historiales; el inicio de cada actividad no está registrado ahí y se toma del tablero Kanban (GitHub Projects) al redactar.

| Actividad | Semanas planificadas | Cierre real (semana) | Aprobación de Román (semana) |
|---|---|---|---|
| A1 | 1 a 3 | 21/10/2026 (9) | 27/10/2026 (10) |
| A2 | 4 y 5 | 30/10/2026, reescrita el 27/10 (10) | 11/11/2026 (12) |
| A3 | 6 y 7 | 30/10/2026 (10) | 11/11/2026 (12) |
| A4 | 8 y 9 | 16/11/2026, enviada (12) | 18/11/2026 (13) |
| A5 | 9 | 16/11/2026, decisiones aprobadas (12) | 19/11/2026 (13) |
| A6 | 10 | 17/11/2026, decisiones aprobadas (13) | 19/11/2026 (13) |
| A7 | 11 | 17/11/2026 (13) | Sin registro de aprobación aparte |
| A8 | 12 a 14 | 18/11/2026 (13) | Sin registro |
| A9 | 15 a 17 | 18/11/2026 (13) | Sin registro |
| A10 | 18 y 19 | 19/11/2026; pasadas finales de los tableros, 25/11 (13 y 14) | Sin registro |
| A11 | 20 y 21 | 30/11/2026 (14) | Enviada el 02/12/2026 |
| A12 | 22 y 23 | 02/12/2026 (15) | Enviada el 02/12/2026 |
| A13 | 24 y 25 | En curso desde el 02/12/2026 (15) | |
| A14 | 20 a 25 | Iniciada el 02/12/2026 (15) | |

**Lo que muestra, a confirmar al redactar:** la Fase I cerró entre 3 y 6 semanas después de lo planificado (A1 en la semana 9 en lugar de la 3; A3 en la 10 en lugar de la 7) y quedó aprobada en la semana 12. Las Fases II a IV recuperaron ese atraso: A12 cerró en la semana 15, con la 23 planificada. Las Fases II y III se cerraron casi juntas (semanas 12 y 13), con solapamientos que el plan no tenía (A7 cerrada antes de la aprobación de A4). El repositorio tiene borradores de las dos primeras fases del 14/08/2026, anteriores al envío del anteproyecto: hay que decidir si se mencionan.

**Extensión:** unas 850 palabras con la tabla (IX tiene 341), unas 3 páginas.

## Capítulo 9. Diseño e implementación

### 9.1 a 9.3: diseño (A4 a A6)

| Subsección | Fuente | Tratamiento |
|---|---|---|
| 9.1 Arquitectura y pipeline | A4 completo (4.1 a 4.9 pasan a 9.1.1 a 9.1.9) | Adaptada con los tres ajustes pendientes: 4.1 alineada con A5, 5.3 (por la interfaz entra la lectura; el MDC es el evento que produce el núcleo); 4.7 con la frase de Santiago sobre el swap de la prueba; 4.8 con quién calcula la latencia (el módulo de persistencia, A6, 6.5). En 4.7, "relevados después de A1" deja de ser cierto si los tres antecedentes entran en 3.4 y pasa a remitir a 3.4. El diagrama de 4.5 pasa a Figura 9.1. "Los componentes propios son una estimación, porque todavía no existen" se mantiene como dicho al diseñar (choque 11). |
| 9.2 Modelo de Datos Canónico | A5 completo (5.1 a 5.8 pasan a 9.2.1 a 9.2.8) | Adaptada: solo numeración y remisiones. |
| 9.3 Diagramas de flujo y despliegue | A6 completo (6.1 a 6.7 pasan a 9.3.1 a 9.3.7) | Adaptada: Figuras 6.1 a 6.5 pasan a 9.2 a 9.6; 6.2 remite a la Figura 9.1. |

Las tablas "Decisión de A4 / A5 / Continúa en" de las síntesis (4.9, 5.8 y 6.7) se conservan con la columna "Continúa en" llevada a secciones del informe.

### 9.4 y 9.5: implementación (A7 a A10)

La implementación hoy está solo en los README de los componentes, que mezclan decisiones con comandos, verificaciones paso a paso y rondas de revisión. Propuesta: al cuerpo van los mecanismos y las decisiones, en el nivel de A4 ("qué hace y por qué", sin nombres de configuración ni comandos), más una tabla de verificación. El resto queda en los README, que el capítulo 13 presenta como documentación técnica del repositorio. No hay anexos: el índice no los prevé y el repositorio cumple ese papel (decisión 3).

| Subsección | Fuente | Tratamiento |
|---|---|---|
| 9.4.1 Entorno contenerizado | A7: `deployments/README.md`, "Qué se decidió" | Nueva: una red, imágenes fijadas por versión, límites de A4, 4.7 con swap igual a la memoria, puertos solo en la estación. Mecanismo de la red que no se pudo cerrar del todo (choque 8). |
| 9.4.2 Simuladores y adaptadores | A8: código de `cmd/simulador-*`, `cmd/adaptador-*` e `internal/envio`; `docs/desafios.md` (entradas de A8) | Nueva: carga fijada (diez dispositivos o compresores por fuente, 30 lecturas por segundo), qué respuesta es aceptación, rechazo o reintento, buffer acotado con descarte contado, timestamp de cada fuente. A8 no tiene README: la fuente es el código y sus pruebas. |
| 9.4.3 Procesador central | A9: `cmd/nucleo/README.md`, "Qué se decidió" | Nueva: aplicación del mapeo, publicación con confirmación, deduplicación por identidad, respuestas según el resultado. |
| 9.4.4 Persistencia y métricas | A10, pasos 1 y 2: `cmd/persistencia/README.md` | Nueva: confirmación después de la escritura, reentrega sin reintento propio, stream de métricas aparte, cálculo de la latencia de ingesta. |
| 9.4.5 Tableros | A10, paso 3: `deployments/grafana/README.md`, "Qué se decidió" | Nueva: los dos tableros, qué contesta cada uno y por qué leen las etiquetas del MDC (lo que A11 comprueba). Una figura del tablero de salud si hace falta (Figura 9.7). |
| 9.4.6 Herramientas de medición | A10, paso 4: `scripts/README.md`, primera parte | Nueva, un párrafo: corrida en carpeta propia, configuración efectiva guardada, "sin observación" en lugar de cero. Las herramientas de A11 a A13 se describen en 10.1.2, 10.2.2 y 10.3. |
| 9.4.7 Verificación de la implementación | "Cómo se verifica" de cada README y las pruebas de Go | Nueva: Tabla con componente, pruebas automáticas y verificaciones sobre el entorno levantado, y dónde está cada registro. |
| 9.5 Desafíos de la implementación | `docs/desafios.md` (once entradas) | Nueva: una tabla con desafío, decisión y sección donde se aplica. Las entradas de A4 y A5 remiten a 9.1 y 9.2; las de A7 a A10 a 9.4; la de A12 a 10.2. El texto de cada entrada queda en el repositorio. |

**Queda en los README:** comandos de arranque, nombres de variables de configuración, verificaciones paso a paso con sus salidas, descripción panel por panel de los tableros, trampas de PowerShell y rondas de revisión.

**Extensión:** unas 9.000 palabras (A4, unas 2.650 sin referencias; A5, unas 2.650; A6, 1.600; implementación nueva, unas 2.000), con seis o siete figuras. Unas 26 páginas. Es el capítulo más largo.

## Capítulo 10. Validación

Abre con un párrafo nuevo que ubica los cuatro aspectos que pidió Román: integridad (10.1 y 10.2), tiempos de recuperación (10.2), consumo de recursos (10.3) y extensibilidad (10.1).

| Subsección | Fuente | Tratamiento |
|---|---|---|
| 10.1 Pruebas funcionales e integración | A11 completo (11.1 a 11.7 pasan a 10.1.1 a 10.1.7) | Adaptada: Figuras 11.1 y 11.2 pasan a 10.1 y 10.2; remisiones; citas textuales del anteproyecto (choque 12). |
| 10.2 Ensayos de resiliencia | A12 completo (12.1 a 12.8 pasan a 10.2.1 a 10.2.8) | Adaptada: Figuras 12.1 y 12.2 pasan a 10.3 y 10.4; remisiones; citas textuales. |
| 10.3 Consumo de recursos y rendimiento en régimen | Pendiente, sale de A13, 13.1 a 13.7 | Se incorpora cuando A13 esté cerrada, con la misma regla. Sus figuras siguen desde la 10.5 y sus tablas, desde la siguiente de 10.2. |

**Extensión:** unas 7.000 palabras (A11, 1.858; A12, 2.592; A13, hasta unas 2.500), unas 20 páginas con figuras y tablas.

## Capítulo 11. Conclusión (nueva)

| Subsección | Contenido | Se respalda en |
|---|---|---|
| 11.1 Respuesta a la pregunta de investigación | La pregunta de 1.1 contestada con lo construido y medido, sin pasar de lo que la evidencia sostiene. | 9.1, 9.2, 10.1 a 10.3 |
| 11.2 Integridad de los datos | Porcentaje persistido en operación normal y ante el corte; balance de la saturación (lo que faltó coincide con lo descartado y contado); un solo punto por identidad pese a las reentregas. | 10.1.5, 10.1.6, 10.2.3 a 10.2.6 |
| 11.3 Tiempos de recuperación | Hitos desde la orden de restablecimiento por escenario y corrida, sin promediar, con el reloj de cada uno; vaciado de los adaptadores en la saturación. | 10.2.3 a 10.2.5 |
| 11.4 Consumo de recursos | Consumo de cada componente frente a su cuota y del conjunto frente al presupuesto de 672 MiB y 2 núcleos. Pendiente de A13. | 9.1.7 y 10.3 |
| 11.5 Extensibilidad | Sumar una fuente no cambió el código del núcleo, la persistencia ni los tableros; qué sí cambió; extensibilidad del esquema. | 10.1.3, 9.2.7 |
| 11.6 Cumplimiento de objetivos y metas | Cada objetivo específico (5.2) y cada hito (5.3) con la sección que lo cumple. El Hito 1 ("documento de requerimientos") se cumple repartido en 2.2, 9.1 y 9.3, y se dice así. | Capítulos 2, 9 y 10 |
| 11.7 Relación con la brecha y límites | Qué aporta el trabajo a la brecha de 3.5, formulada como "no aparece cubierta en los antecedentes revisados". Límites: estación x86 en lugar del dispositivo de referencia, datos simulados, solo fallas de InfluxDB, una corrida en los escenarios 1 y 3. | 3.5, 9.1.7, 10.1.7, 10.2.8 |

**Extensión:** unas 1.400 palabras, 4 páginas.

## Capítulo 12. Trabajo futuro (nueva)

Solo lo que el trabajo dejó fuera de forma explícita, dicho como extensión posible y no como compromiso (decisión 8).

| Subsección | Contenido | Se respalda en |
|---|---|---|
| 12.1 Una tercera fuente con OPC UA | A2 la deja "como extensión futura, no por una limitación del protocolo"; el mapeo hacia el MDC sigue haciendo falta. | 2.2.3, 9.2.7 |
| 12.2 Medición en el dispositivo de referencia | Docker no emula ARM: los resultados aproximan. Medir en un CM4 o equivalente diría si el presupuesto alcanza en el equipo real. | 9.1.7, 10.3 |
| 12.3 Otros tipos de falla | La Fase IV del plan nombraba pérdida de conectividad y latencia artificial; el Alcance limitó los ensayos a la base de datos y no se inyectaron. | 7.2, 6.1, 10.2.1 |

**Extensión:** unas 400 palabras, 1 página.

## Capítulo 13. Material entregado (nueva)

| Subsección | Contenido | Se respalda en |
|---|---|---|
| 13.1 Repositorio | Dónde está, licencia MIT y qué se versiona. CLAUDE.md, `.claude/` y AGENTS.md están fuera del repositorio. | `README.md`, `LICENSE`, `.gitignore` |
| 13.2 Estructura | Árbol comentado: `docs/` (anteproyecto, un directorio por actividad, `desafios.md`), `cmd/`, `internal/`, `config/`, `deployments/`, `scripts/`, `docker-compose.yml`, `Dockerfile`, `go.mod`. Tabla actividad y ubicación. | `docs/README.md` |
| 13.3 Documentación técnica de cada componente | Qué README acompaña a cada componente y qué contiene (decisiones, cómo se levanta, cómo se verifica). | Los cinco README de la Fase III |
| 13.4 Evidencia de los ensayos | Carpetas de corrida (`AAAA-MM-DD_HHMMSS-escenario`) de A11 a A13 y la prueba de viabilidad de A4; cada README de validación como índice. | `docs/validation/*/README.md`, `docs/design/architecture/technical-test/` |
| 13.5 Reproducción | Requisitos y el comando de arranque; el detalle, en los README. | `deployments/README.md` |

**Pendiente fuera de este trabajo:** el `README.md` raíz todavía dice "El código del prototipo se suma en la Fase III". Hay que actualizarlo antes de entregar; no está en `docs/report/` y no lo toco.

**Extensión:** unas 700 palabras con el árbol, 2 o 3 páginas.

## Capítulo 14. Glosario y siglas (nueva)

| Subsección | Contenido | Se respalda en |
|---|---|---|
| 14.1 Siglas | Las que aparecen en el informe, con su expansión: CM4, CPU, DAG, EDA, HTTP, IIoT, IoT, JSON, MDC, MQTT, OOM, OPC UA, PLC, PyMEs, QoS, RFC, SI, TCP, TSM, UTC, WIP, YAML y las que aparezcan al redactar. | Todo el informe |
| 14.2 Glosario | Términos propios del trabajo con la definición que les da su capítulo: adaptador, lectura, evento, identidad, mapeo, núcleo, módulo de persistencia, stream, consumidor, confirmación, reentrega, contrapresión, buffer, latencia de ingesta, porcentaje persistido, corrida, escenario; y los préstamos en inglés con cursiva (*polling*, *pub/sub*, *buffering*, *backpressure*, *sink*). | 3.1, 9.1, 9.2, 10.1, 10.2 |

Cada definición se toma del lugar del informe donde el término se define, sin agregar significado. **Extensión:** 2 o 3 páginas.

## Capítulo 15. Bibliografía

IEEE, una sola lista, en orden de primera aparición en el informe completo. La tabla se calculó con un script que recorrió las citas de cada fuente en el orden de los capítulos (anteproyecto I, II, VI; A2; A3; A1 con los tres antecedentes nuevos después de NiFi/MiNiFi; anteproyecto V, III, VIII, VII, IX; A4; A5; A6; A11; A12), no a mano. A6, A11 y A12 no tienen citas. Los capítulos nuevos (1.3, 8.3, 8.4, 9.4, 9.5, 11 a 14) no agregan fuentes: si alguno cita, es con un número existente (por ejemplo OPC UA en 12.1).

| Nuevo | Fuente | Anteproyecto | Entregables | Primera aparición |
|---|---|---|---|---|
| [1] | Foro Económico Mundial, Global Lighthouse Network | [1] | | 1.1 |
| [2] | Foro Económico Mundial, data and analytics | [2] | | 1.1 |
| [3] | Shi et al., Edge Computing | [8] | [2] (duplicado) | 2.1 |
| [4] | Hohpe y Woolf, Enterprise Integration Patterns | [9] | [1] (duplicado) | 2.1 |
| [5] | Majors et al., Observability Engineering | [10] | [3] (duplicado) | 2.1 |
| [6] | Hernández Sampieri et al., Metodología de la investigación | [11] | | 2.1 |
| [7] | Reis y Housley, Fundamentals of Data Engineering | [12] | | 2.1 |
| [8] | Anderson, Kanban | [13] | | 2.1 |
| [9] | Rosenthal y Jones, Chaos Engineering | [14] | [4] (duplicado) | 2.1 |
| [10] | Modbus Application Protocol Specification | | [11] | 2.2 |
| [11] | OPC UA | | [12] | 2.2 |
| [12] | MQTT 5.0 | | [13] | 2.2 |
| [13] | PROFINET IO Conformance Classes | | [14] | 2.2 |
| [14] | LoRaWAN L2 1.0.4 | | [15] | 2.2 |
| [15] | Dellisanti, tesis de maestría | [3] | [7] (duplicado) | 2.2 (A2, LoRaWAN) |
| [16] a [37] | Las 22 fuentes de A3, en el mismo orden | | [16] a [37], sin cambio de número | 2.3 |
| [38] | Node-RED Documentation | [5] (reemplazada) | [5] | 3.3 |
| [39] | eKuiper Documentation | [4] (reemplazada) | [6] | 3.3 |
| [40] | Apache NiFi y MiNiFi | | [8] | 3.3 |
| [41] | Rosa-Bilbao, Sensors 2026 | | [44] (relevada después de A1) | 3.2 o 3.3 |
| [42] | Habib et al., Sensors 2022 | | [46] (relevada después de A1) | 3.2 o 3.3 |
| [43] | Wong et al., IEEE INDIN 2026 | | [45] (relevada después de A1) | 3.2 o 3.3 |
| [44] | Su y Zhang, LZDP | [6] | [9] (duplicado) | 3.3 |
| [45] | Dai et al., Zerrow | [7] | [10] (duplicado) | 3.3 |
| [46] | NATS, Ack responses and redelivery | | [38] | 9.1 |
| [47] | NATS, Consumers | | [39] | 9.1 |
| [48] | NATS, Retention policies | | [40] | 9.1 |
| [49] | NATS, Streams | | [41] | 9.1 |
| [50] | InfluxDB, FAQ de puntos duplicados | | [42] | 9.1 |
| [51] | Raspberry Pi Compute Module 4 | | [43] | 9.1 |
| [52] | Kontron AL Pi-Tron CM4 | | [47] | 9.1 |
| [53] | Grafana, Install Grafana | | [48] | 9.1 |
| [54] | InfluxDB line protocol reference | | [49] | 9.2 |
| [55] | BIPM, Sistema Internacional de Unidades | | [50] | 9.2 |
| [56] | RFC 3339 | | [51] | 9.2 |
| [57] | InfluxDB schema design | | [52] | 9.2 |
| [58] en adelante | Fuentes nuevas de A13, si las hay | | | 10.3 |

**Resumen:** 57 fuentes (14 del anteproyecto más 52 de los entregables, menos 7 duplicadas y 2 reemplazadas). A13 solo puede agregar al final, porque todo lo que sigue a 10.3 reutiliza números existentes.

**Duplicadas** (mismo registro en el anteproyecto y en A1): Shi, Hohpe y Woolf, Majors, Rosenthal y Jones, Dellisanti, LZDP y Zerrow. Para Dellisanti se usa el registro de A1 (igual al de la copia de trabajo, con relatores y enlace); para Zerrow, el de A1 (arXiv v2, mayo de 2025; el anteproyecto dice abril de 2025, sin versión).

**Reemplazadas:** las entradas [4] eKuiper y [5] Node-RED del anteproyecto apuntan a la portada de cada proyecto (2024) y solo las cita la Sección IV, que no entra. Quedan las de A1, que apuntan a la documentación consultada en octubre de 2026.

**Si Wong no se suma a A1:** aparece por primera vez en 9.1.7 y se corren solo nueve números: LZDP y Zerrow pasan a [43] y [44], las cinco fuentes de NATS e InfluxDB de A4 y el CM4 pasan a [45] a [50], Wong queda [51] y desde Kontron ([52]) todo sigue igual.

**Remisiones dentro del texto que cambian aparte del número:** A4, 4.7 cita "[44], [45] y [46]" en el orden Rosa-Bilbao, Wong, Habib; con la numeración nueva quedan [41], [43] y [42], y la frase se reordena para que la lista quede creciente.

### Figuras y tablas

Se numeran por capítulo (Figura 9.1, Tabla 2.3). Hoy solo A6, A11 y A12 numeran figuras, y ningún entregable numera sus tablas (la "Tabla 1" de A1, 2.3.F es la de un artículo y no cambia). Propuesta: todas las tablas del cuerpo llevan número y título (decisión 9).

| Hoy | Pasa a |
|---|---|
| Gantt del anteproyecto, IX.B (sin número) | Figura 8.1 |
| Diagrama de A4, 4.5 (sin número, `diagrama-4-5.png`) | Figura 9.1 |
| A6, Figuras 6.1 a 6.5 | Figuras 9.2 a 9.6 |
| Captura del tablero de salud, si se agrega en 9.4.5 | Figura 9.7 |
| A11, Figuras 11.1 y 11.2 | Figuras 10.1 y 10.2 |
| A12, Figuras 12.1 y 12.2 | Figuras 10.3 y 10.4 |
| Figuras de A13 | Desde la Figura 10.5 |
| A2, una tabla (protocolos relevados) | Tabla 2.1 |
| A3, cinco tablas (tres matrices, la sensibilidad del lenguaje y el stack final) | Tablas 2.2 a 2.6 |
| A1, matriz comparativa | Tabla 3.1 |
| Cronograma real, nueva | Tabla 8.1 |
| A4, cuatro tablas | Tablas 9.1 a 9.4 |
| A5, siete tablas | Tablas 9.5 a 9.11 |
| A6, una tabla | Tabla 9.12 |
| Implementación, nuevas (verificación, desafíos) | Tablas 9.13 y 9.14 |
| A11, cuatro tablas | Tablas 10.1 a 10.4 |
| A12, ocho tablas | Tablas 10.5 a 10.12 |
| Tablas de A13 | Desde la Tabla 10.13 |

## Choques entre "tal cual" y las convenciones o decisiones posteriores

Listados para decidir. No se corrigió nada.

1. **Rayas.** En el texto que entra: la portada ("Universidad Católica de Santiago del Estero — Sede Rafaela") y tres rangos con guion medio en IX ("A1–A14", "A4–A6", "A11–A13"), que los entregables tampoco usan. Las otras diez rayas del anteproyecto están en IV, que no entra.
2. **Cursivas.** El anteproyecto no usa cursiva en el cuerpo (solo en los títulos de la bibliografía). Según las convenciones llevarían cursiva *buffering* (III.B, VII.B, VIII.A), *backpressure* (VIII.A) y *pilot purgatory* (I). "benchmarking" (VII.A), "end-to-end" (VII.B) y "WIP" (VII.C) no están en la lista: definir.
3. **Nombre con tildes.** La portada del PDF enviado dice "Santiago Nicolás Martínez"; el nombre real no las lleva. La copia de trabajo ya lo tiene bien: el choque existe solo si se usara el PDF.
4. **Seis etapas y Reis y Housley** (VI): el pipeline "se fundamenta en los principios del Ciclo de Vida de la Ingeniería de Datos [12]" y a continuación enumera seis etapas (generación, ingesta, transformación, transporte, almacenamiento y consumo). El libro define cinco; las seis son una adaptación propia (decisión registrada en A4). Tal cual, el texto puede leerse como si las seis vinieran de la fuente.
5. **Tipos de falla de la Fase IV** (VII.B): "pérdida de conectividad, indisponibilidad temporal de servicios y latencia artificial", mientras VIII.A limita los ensayos a "fallas lógicas y cortes temporales del servicio de base de datos". A12 aplicó VIII.A y lo dice en 12.1; el capítulo 7 mostraría una promesa más amplia sin esa aclaración.
6. **Benchmarking** (VII.A): "Mediante técnicas de benchmarking, se analizan los atributos [...] de las herramientas candidatas". A3, 3.1 aclara que se compararon benchmarks publicados, sin pruebas propias de cada candidato.
7. **Hito 1** (III.C): "Documento de requerimientos que incluya el análisis de protocolos y los diagramas de bloques". No hubo un documento único: está repartido en A2, A4 y A6. Se propone decirlo en 11.6 y dejar III.C tal cual.
8. **Red interna cerrada** (VIII.A): "una red lógica interna cerrada". A7 dejó una sola red con los puertos publicados solo en la estación, porque la red marcada como interna cortaba el acceso a Grafana y al monitoreo (`docs/desafios.md`). Tal cual, el Alcance describe algo que no quedó exactamente así.
9. **Antecedentes del anteproyecto** (IV): contiene los cinco errores ya corregidos en la copia y varias afirmaciones que A1 reformuló. Al no entrar IV, el choque desaparece; queda anotado por si se decide incluirla.
10. **Encabezados de A1:** numerados "1." y "2.1." con las etiquetas "(A1.1)" y "(A1.2)", distinto del resto. Se resuelve con la renumeración. A1 escribe "Edge Computing" con mayúsculas.
11. **Tiempos de los entregables de diseño:** A2 ("el módulo de simulación generará", "la cantidad exacta se fija en Fase III"), A3 (menciones a lo que "se mide en la Fase IV") y A4 ("porque todavía no existen") hablan desde antes de la implementación. La regla de tiempos verbales es para el anteproyecto. Propuesta: mantener la voz del diseño y cambiar solo las frases que remiten a algo ya resuelto, con la remisión a donde se resolvió.
12. **Citas textuales del anteproyecto en A4, A11 y A12:** citan el texto enviado, con sus tiempos ("se realizará exclusivamente sobre datos simulados", en A11, 11.1). Si los capítulos 6 y 7 pasan a pasado, la cita ya no coincide con el capítulo. Propuesta: atribuirlas al anteproyecto aprobado (25/08/2026) con su sección original y la remisión al capítulo ("anteproyecto, VIII.B; capítulo 6").
13. **"Alcance de la actividad" y "Síntesis y relación con las actividades siguientes"** (A2, A4, A5, A6, A11, A12): hablan de "esta actividad" y de lo que viene en otra actividad. Se adaptan a "esta sección" y a remisiones del informe.

## Decisiones que necesitan aprobación

1. La Sección IV del anteproyecto no entra; el capítulo 3 es A1.
2. A2 y A3 completos en el capítulo 2, después del marco teórico.
3. Implementación en el cuerpo a nivel de mecanismos (9.4) más la tabla de desafíos (9.5); sin anexos, con los README presentados en el capítulo 13.
4. Los tres antecedentes nuevos, incluido Wong, en el Grupo 1 de A1, después de NiFi/MiNiFi.
5. Texto base del anteproyecto: la copia de trabajo.
6. Si entra 7.4 y si menciona la revisión asistida por herramientas de IA.
7. Semana 1 del cronograma real: la del 25/08/2026; inicio de cada actividad tomado del Kanban; si se mencionan los borradores de agosto.
8. Capítulo 12 con las tres extensiones de la tabla, o solo OPC UA.
9. Numerar todas las tablas del cuerpo.
10. Cómo resolver cada choque de la lista anterior.

**Extensión total estimada:** unas 34.000 palabras más figuras, tablas, glosario y bibliografía, del orden de 100 páginas. Los capítulos 3 y 9 son la mitad del total.
