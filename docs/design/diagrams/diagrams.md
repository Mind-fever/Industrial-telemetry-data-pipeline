# A6. Diagramas de Flujo de Datos y de Despliegue

## 6.1. Alcance de la actividad

Esta actividad elabora los "diagramas de flujo de datos y diagramas de despliegue de la solución" (Sección VII.B), con los que la metodología documenta "de forma abstracta las interacciones entre componentes funcionales y mecanismos de persistencia" (Sección VII.A). No toma decisiones nuevas: cada diagrama dibuja decisiones de A4 y A5 y remite a la sección donde se tomaron. Los puertos, los nombres de los servicios y los parámetros de configuración se fijan en la Fase III.

Los diagramas se escriben en Mermaid, un formato de texto que se guarda en el repositorio, así que un cambio en un diagrama queda en el historial como cualquier otro cambio. El anteproyecto no fija una notación, y lo que se dibuja (componentes, almacenes, mensajes en el tiempo y contenedores en una estación) se lee sin conocer UML.

En los diagramas de flujo, las líneas llenas son telemetría y las punteadas son métricas. En el de despliegue, las líneas llenas son conexiones entre contenedores, con sus datos en disco y con el navegador, y las punteadas, conexiones que solo llevan métricas. En los dos casos, los cilindros son almacenes de datos. En los de secuencia, las flechas punteadas son respuestas.

## 6.2. Arquitectura lógica

El diagrama de bloques de A4, 4.5, es la arquitectura lógica que pide el marco teórico (Sección VI), y no se vuelve a dibujar. Los diagramas de A6 lo detallan desde cuatro lados. El flujo de datos (6.3) muestra qué forma tiene el dato en cada tramo y dónde se aplica el MDC. Los diagramas de secuencia (6.4) muestran en qué orden ocurren la confirmación, el corte de la base y los rechazos. El flujo de métricas (6.5) muestra el camino de la observabilidad, y el despliegue (6.6), dónde corre cada componente y con qué límites.

## 6.3. Flujo de datos de la telemetría

**Figura 6.1.** Flujo de datos de la telemetría (`flujo-datos.mermaid`).

El dato cambia de forma tres veces. El adaptador convierte los registros o el payload en lecturas, una por variable (A5, 5.2). El núcleo convierte cada lectura en un evento canónico con el mapeo de su fuente (A5, 5.3 y 5.4). La persistencia escribe el evento como un punto de la medición `telemetria` (A5, 5.5).

El diagrama separa lo que depende del protocolo de lo que no. Antes del núcleo, cada adaptador trabaja con su protocolo. Después, la mensajería, la persistencia, InfluxDB y Grafana reciben lo mismo de cualquier fuente. El núcleo queda en la frontera y los archivos de mapeo son el único almacén que lee: ahí cambia el significado del dato (A4, 4.4, y A5, 5.3). El MDC aparece en una flecha y no en una caja porque es un formato, el evento, y no un componente: el núcleo es el que lo produce.

También aparecen los dos buffers del camino. El de cada adaptador, en memoria, guarda las lecturas que quedaron sin respuesta o con fallo recuperable (A4, 4.4). El stream de telemetría, en disco, guarda los eventos hasta que se persisten (A4, 4.6). La confirmación de la persistencia no está, porque no es un dato sino una señal de control, y se ve en 6.4. Las lecturas rechazadas tampoco: se cuentan y llegan como métricas (6.5).

## 6.4. Flujos ante fallas

La confirmación y la contrapresión dependen del orden en que ocurren las cosas, que un diagrama de flujo no muestra. Por eso se dibujan como diagramas de secuencia.

**Figura 6.2.** Escritura confirmada y corte de la base de datos (`secuencia-escritura.mermaid`).

En operación normal, el núcleo le responde al adaptador recién cuando la mensajería guardó el evento en disco. Por eso puede avisarle si la mensajería lo rechazó. La persistencia pide eventos cuando está lista, escribe el punto y confirma solo después de que InfluxDB respondió bien. Recién entonces la mensajería borra el evento (A4, 4.5).

Durante un corte, la persistencia no confirma y la mensajería acumula en disco lo que sigue publicando el núcleo. Cuando vence la espera de confirmación, la mensajería vuelve a entregar el evento la próxima vez que la persistencia pide eventos, y es la única que reentrega. Al volver la base, la persistencia escribe lo acumulado. Si una copia llega mientras la escritura anterior sigue en curso, cae sobre el mismo punto, porque el timestamp se fijó una sola vez (A4, 4.6). El diagrama muestra el corte de la base porque es el caso que fija el Alcance: "fallas lógicas y cortes temporales del servicio de base de datos" (Sección VIII.A).

**Figura 6.3.** Rechazos y contrapresión (`secuencia-rechazos.mermaid`).

El diagrama separa tres casos, porque cada uno termina distinto:

- **Dato que el adaptador no puede decodificar:** no se envía y se cuenta como rechazado (A5, 5.2).
- **Lectura que el núcleo no puede transformar**, por ejemplo con un origen que no está en el mapeo: el núcleo la descarta, la cuenta y responde con rechazo definitivo. El adaptador no la reenvía, porque reenviarla daría siempre el mismo resultado (A4, 4.4, y A5, 5.4).
- **Mensajería llena:** el núcleo cuenta el rechazo y responde con fallo recuperable. El adaptador guarda la lectura en su buffer o, si el buffer está lleno, la descarta y cuenta el descarte. Cada reenvío desde el buffer se vuelve a publicar y, si la mensajería sigue llena, termina igual (A4, 4.6).

Así, la contrapresión llega hasta el adaptador sin un mecanismo propio, solo con las respuestas del núcleo. No llega hasta la fuente: el adaptador Modbus sigue consultando y el simulador MQTT sigue publicando, y lo que no entra se cuenta. Cada descarte queda contado en el componente donde ocurre.

## 6.5. Flujo de las métricas

**Figura 6.4.** Flujo de las métricas del pipeline (`flujo-metricas.mermaid`).

Las métricas no pasan por el MDC y van por la mensajería, en un stream propio, para no ocupar el buffer de la telemetría (A4, 4.8). Cada adaptador, el núcleo y el módulo de persistencia publican sus contadores y un aviso periódico de actividad. Los adaptadores publican directo en la mensajería, sin pasar por el núcleo, así que su contador de descartes sigue llegando aunque el núcleo se caiga. El módulo de persistencia consulta además el monitoreo de NATS (`/varz` y `/jsz`) y lo publica como métricas. Después lee el stream de métricas y las escribe en InfluxDB, en mediciones aparte de la telemetría (A5, 5.5).

El tablero de salud muestra lo que pide el Alcance: "la latencia de ingesta, el estado de actividad de los nodos y las tasas de error de procesamiento" (Sección VIII.A). La latencia la calcula el módulo de persistencia, que es el único que conoce el timestamp del evento y el momento en que la escritura quedó confirmada (A4, 4.8).

Como el tablero lee de InfluxDB, durante un corte de la base no muestra datos nuevos. Las métricas se acumulan en su stream y completan el hueco cuando la base vuelve (A4, 4.8). Si el que se cae es el módulo de persistencia, no se escribe ninguna métrica, y el tablero muestra que dejaron de llegar los avisos de todos los componentes.

## 6.6. Despliegue

**Figura 6.5.** Despliegue en una estación de trabajo (`despliegue.mermaid`).

Todo corre en contenedores sobre una única estación de trabajo (Sección VIII.A), declarados en un archivo de Docker Compose (A3, 3.5) y conectados por una red interna. No hay varios nodos, porque la Sección VIII.B los excluye. Los contenedores forman tres grupos:

- **Middleware:** los dos adaptadores, el núcleo, NATS JetStream, el módulo de persistencia e InfluxDB. Cada uno tiene su límite de memoria y de CPU, y en total suman 672 MiB y 2,0 núcleos (A4, 4.7).
- **Grafana:** tiene su propio límite, de 512 MiB y 1,0 núcleo, y se informa aparte porque está fuera del camino del dato (A4, 4.7).
- **Entorno simulado:** los dos simuladores y Mosquitto, sin límite y fuera del presupuesto, porque no son parte del middleware (A4, 4.3).

Los límites aproximan el dispositivo de referencia, un CM4 de 2 GB: el middleware, Grafana y una reserva para el sistema operativo y Docker suman 1696 de 2048 MiB (A4, 4.7). Docker limita cada contenedor, pero no emula el procesador ARM del dispositivo, así que la estación aproxima el comportamiento del equipo, no lo reproduce.

El diagrama muestra también lo que se guarda en disco: los streams de NATS, los datos de InfluxDB y los archivos de mapeo, que el núcleo lee al arrancar (A5, 5.4). El núcleo y la persistencia publican sus métricas por la misma conexión con NATS que usan para la telemetría, y por eso solo los adaptadores publican por una línea de métricas propia (A4, 4.8). La línea punteada restante es la consulta de la persistencia al monitoreo de NATS. Entre contenedores no hay cifrado ni autenticación robusta, porque la Sección VIII.B los excluye y supone un laboratorio de confianza.

## 6.7. Síntesis y relación con las actividades siguientes

| Diagrama | Qué representa | Continúa en |
|---|---|---|
| Arquitectura lógica (A4, 4.5) | Componentes y conexiones | Fase III (A7 a A10) |
| Figura 6.1, flujo de datos | Forma del dato en cada tramo y el núcleo como único punto donde cambia el significado | A9, A11 |
| Figura 6.2, escritura y corte | Confirmación después de escribir, acumulación en disco, reentrega y recuperación | A10, A12 |
| Figura 6.3, rechazos | Rechazo definitivo y fallo recuperable, y contrapresión hasta el adaptador | A8, A9, A12 |
| Figura 6.4, métricas | Stream propio, adaptadores directo a la mensajería y los tres indicadores del tablero de salud | A10, A13 |
| Figura 6.5, despliegue | Una estación, límites por contenedor y Grafana aparte | A7, A13 |
