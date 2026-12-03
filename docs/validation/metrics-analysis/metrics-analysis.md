# A13. Análisis de métricas y resultados

## 13.1. Alcance de la actividad

La Fase IV del anteproyecto prevé la "evaluación del comportamiento del diseño arquitectónico mediante análisis cuantitativo de métricas de rendimiento, resiliencia y observabilidad, incluyendo latencia de ingesta, mensajes procesados por unidad de tiempo, porcentaje de mensajes correctamente persistidos, comportamiento del mecanismo de buffering, utilización de recursos y tiempos de recuperación" (Sección VII.B). El objetivo específico de la Sección III.B agrupa esas métricas en rendimiento ("latencia de ingesta, mensajes procesados por unidad de tiempo"), resiliencia y observabilidad interna ("utilización de recursos, estado de los componentes e indicadores de actividad del pipeline").

A11 y A12 ya midieron el porcentaje persistido, los tiempos de recuperación y el comportamiento del buffer. A13 mide la latencia de ingesta, los eventos por segundo y la utilización de recursos en régimen nominal, y lee de A12 la latencia y los recursos durante el corte y la recuperación.

Los recursos se comparan con el presupuesto de A4, 4.7, que da valores a lo que pide la Sección VIII.A: "límites fijos de asignación de memoria y capacidad de procesamiento en los contenedores del middleware, aproximando restricciones de recursos características de determinados entornos de computación en el borde". La Sección VIII.B restringe "el análisis de rendimiento a las capacidades operativas de la estación de trabajo asignada".

## 13.2. Entorno y procedimiento

La estación tiene un Intel Core i5-1345U (10 núcleos, 12 hilos) y 15,7 GiB de memoria. Docker Desktop corre en una máquina virtual WSL2 con 12 CPU y 7,6 GiB asignados, con imágenes x86-64. Cada componente del middleware tiene los límites de A4, 4.7, sin swap, y la configuración efectiva de cada corrida se comparó contra ellos sin diferencias.

Se hicieron tres corridas de régimen nominal, cada una en un proyecto de ensayo nuevo y con su propio almacenamiento:
- **Carga:** las dos fuentes simuladas de A8, de 30 lecturas por segundo cada una.
- **Duración:** 5 minutos de estabilización y 60 minutos de medición, delimitados por una marca de inicio y una de fin, la ventana nominal.
- **Condiciones:** el tablero de Grafana cerrado, sin capturas de red ni otros contenedores en marcha.

Las tres corridas usaron la misma versión del código y terminaron sin terminaciones por falta de memoria ni muestras de métricas faltantes.

- **Eventos por segundo:** diferencias de los contadores acumulativos que publica cada componente cada 10 s, con los puntos de InfluxDB como contraste.
- **Latencia de ingesta:** la calcula el módulo de persistencia desde el timestamp del dato hasta que recibe la respuesta HTTP 204 de InfluxDB (A6, 6.5), y la resume cada 10 s por fuente con la media, el máximo y los percentiles de esa ventana.
- **Recursos:** se combinan dos fuentes. Una es un muestreo de cada contenedor, con una toma cada 8,4 s en promedio. La otra son los contadores del sistema operativo para cada contenedor (el cgroup), que se leyeron poco después de las marcas de inicio y de fin. La CPU media corresponde al intervalo entre esas dos lecturas, y los contadores dicen además si un contenedor encontró su límite de memoria o fue terminado por falta de ella. La memoria máxima muestreada se calcula con las tomas completas dentro de la ventana nominal.

## 13.3. Mensajes procesados por unidad de tiempo

La unidad es el evento de telemetría por segundo. Las tasas calculadas con los contadores cubren 3.589,8 s de la ventana nominal (el 99,7 %), porque las muestras llegan cada 10 s. El contraste cuenta los puntos de InfluxDB por su timestamp en la ventana nominal completa, de 3.600,01 s.

| Etapa | Corrida 1 | Corrida 2 | Corrida 3 |
|---|---|---|---|
| Carga prevista (A8) | 60 | 60 | 60 |
| Lecturas de los adaptadores (Modbus + MQTT) | 30,002 + 30,002 | 30,002 + 30,002 | 30,002 + 30,002 |
| Eventos publicados por el núcleo | 60,004 | 60,003 | 60,003 |
| Eventos escritos por la persistencia | 60,004 | 60,003 | 60,003 |
| Contraste: puntos en InfluxDB (Modbus + MQTT) | 30,008 + 30,008 | 30,000 + 30,008 | 30,000 + 30,008 |

En las tres corridas, el pipeline procesó la carga prevista sin acumular atraso. No hubo rechazos, descartes, reentregas ni fallos de escritura. El máximo observado fue de tres eventos de telemetría pendientes de entrega a la persistencia. En el contraste, cada fuente tuvo 108.000 o 108.030 puntos en la ventana, es decir 3.600 o 3.601 tandas de 30 lecturas, según dónde cayeron los bordes.

La mayor carga ensayada en A13 fue la de A8. En A12, la saturación se provocó reduciendo la capacidad de almacenamiento durante una falla de InfluxDB.

## 13.4. Latencia de ingesta

**Régimen nominal.** En cada corrida se registraron 107.700 observaciones de latencia por fuente, distribuidas en 359 ventanas, con una cobertura del 99,7 % de la ventana nominal.

| Fuente | Corrida | Media ponderada | Máximo | p95 por ventana (mínimo / mediana / máximo) |
|---|---|---|---|---|
| Modbus | 1 | 65,2 ms | 137,1 ms | 92,8 / 110,6 / 125,2 ms |
| Modbus | 2 | 65,4 ms | 143,4 ms | 93,0 / 112,7 / 130,2 ms |
| Modbus | 3 | 66,1 ms | 139,8 ms | 97,7 / 110,7 / 126,1 ms |
| MQTT | 1 | 69,7 ms | 135,3 ms | 97,9 / 115,2 / 125,7 ms |
| MQTT | 2 | 67,7 ms | 168,7 ms | 97,2 / 111,6 / 129,2 ms |
| MQTT | 3 | 68,0 ms | 144,9 ms | 96,2 / 114,6 / 130,6 ms |

La media pondera cada ventana por sus eventos. Los p95 resumen las ventanas de 10 s y no son un p95 de la corrida, porque los percentiles de ventanas distintas no se combinan. Las dos fuentes miden tramos distintos (A4, 4.8): en Modbus la latencia empieza cuando el adaptador lee el registro, y en MQTT incluye el paso por el broker, que está fuera del middleware.

**Durante el corte y la recuperación (evidencia de A12).** La persistencia asigna cada observación a la ventana de 10 s en la que recibió el 204 de InfluxDB. Un dato generado durante el corte aporta su latencia recién cuando se escribe, en la recuperación.

| Corrida de A12 | Corte efectivo | Observaciones de latencia (las dos fuentes) | Latencia máxima | Mayor p95 por ventana |
|---|---|---|---|---|
| Escenario 1, detención | 3.604,6 s | 217.482 | 3.608 s | 3.507 s |
| Pausa 1 | 603,5 s | 36.840 | 604,0 s | 574,0 s |
| Pausa 2 | 603,2 s | 36.356 | 603,1 s | 573,1 s |
| Pausa 3 | 603,2 s | 36.360 | 603,1 s | 573,1 s |
| Escenario 3, saturación | 603,9 s | 24.535 | 607,0 s | 590,9 s |

Los conteos y percentiles abarcan las ventanas completas de 10 s que se superponen con la recuperación. Las observaciones suman las dos fuentes, y la última columna es el mayor p95 entre las fuentes y ventanas incluidas. En la detención y las pausas, se midió cuánto tardó la persistencia en confirmar en JetStream los mensajes hasta el último que había en el stream al ordenar el restablecimiento: entre 15,2 y 15,8 s en la detención y entre 2,0 y 2,6 s en las pausas (A12, 12.3 y 12.4). En cada pausa, una sola ventana con escrituras se superpuso con la recuperación, con unas 18.000 observaciones por fuente. En la saturación, las confirmaciones alcanzaron aquel mensaje entre 4,54 y 5,06 s, pero el intervalo usado para la tabla se extendió hasta los 19,5 s, cuando los dos adaptadores ya habían informado por primera vez cero pendientes. Por eso entran dos ventanas con escrituras y 24.535 observaciones, menos que en las pausas porque una parte de las lecturas se descartó (A12, 12.5). Las ventanas se ubican respecto de las órdenes cruzando el reloj de Docker con el de la estación, cuyo desfase solo se acotó en el escenario 3.

En todas las ventanas completas del corte, la persistencia siguió informando sus contadores y no registró ninguna respuesta HTTP 204 de InfluxDB para telemetría. Al volver la base, los datos más antiguos esperaron aproximadamente la duración del corte. Esa espera no es el tiempo de recuperación. La latencia mide cuánto esperó cada dato, desde que se tomó hasta el 204 de su escritura. El tiempo de recuperación mide cuánto tardó el sistema, desde la orden de restablecimiento, en confirmar en JetStream el atraso acumulado. Después de la recuperación, la media quedó entre 63,9 y 74,4 ms en las cinco corridas.

## 13.5. Utilización de recursos frente al presupuesto

La tabla informa la CPU media entre las dos lecturas del cgroup y la memoria máxima de las tomas completas dentro de la ventana nominal.

| Componente | Cuota (A4, 4.7) | CPU media, corridas 1 / 2 / 3 (núcleos) | Memoria máxima, corridas 1 / 2 / 3 (MiB) |
|---|---|---|---|
| NATS JetStream | 0,5 núcleos y 192 MiB | 0,043 / 0,045 / 0,045 | 29,3 / 27,1 / 28,5 |
| InfluxDB | 0,5 núcleos y 352 MiB | 0,005 / 0,005 / 0,005 | 72,4 / 57,1 / 59,4 |
| Adaptador Modbus | 0,25 núcleos y 32 MiB | 0,007 / 0,007 / 0,007 | 8,8 / 10,2 / 10,6 |
| Adaptador MQTT | 0,25 núcleos y 32 MiB | 0,009 / 0,009 / 0,009 | 9,2 / 12,1 / 11,2 |
| Núcleo | 0,25 núcleos y 32 MiB | 0,022 / 0,022 / 0,023 | 11,4 / 12,2 / 12,0 |
| Persistencia | 0,25 núcleos y 32 MiB | 0,023 / 0,023 / 0,023 | 13,0 / 14,5 / 12,3 |
| Middleware (los seis) | 2,0 núcleos y 672 MiB | 0,108 / 0,112 / 0,112 | 141,9 / 131,3 / 132,1 (pico conjunto) |
| Grafana, aparte | 1,0 núcleo y 512 MiB | 0,006 / 0,006 / 0,006 | 116,1 / 122,1 / 110,4 |

El pico conjunto es la mayor suma de los seis componentes en una misma toma con datos de los seis, no la suma de los máximos de cada uno.

![Figura 13.1](figura-13-1-recursos.png)

*Figura 13.1. Uso de cada componente frente a su cuota en las tres corridas nominales: CPU media como porcentaje de la cuota de CPU (arriba) y memoria máxima muestreada como porcentaje del límite de memoria (abajo).*

En las tres corridas, la CPU media del middleware fue del 5,4 % al 5,6 % de los 2 núcleos del presupuesto, y su pico conjunto muestreado de memoria, del 19,5 % al 21,1 % de los 672 MiB. Por componente:
- **Memoria muestreada:** la persistencia alcanzó la mayor proporción de su límite de memoria en el muestreo: 45,4 % en la corrida 2.
- **Máximo del cgroup:** es otra medida, que también cuenta la caché de archivos. En la corrida 1 subió entre las dos lecturas hasta 28,0 de 32 MiB en el núcleo y 28,8 de 32 MiB en la persistencia.
- **CPU:** la cuota frenó al núcleo en el 0,03 % y el 0,06 % de los intervalos en que se controla esa cuota, en las corridas 2 y 3, respectivamente.

En las tres corridas, los contadores de los siete contenedores registraron cero encuentros con el límite de memoria y cero terminaciones por falta de memoria. La CPU media fue similar en las tres corridas. La memoria varió más entre ellas: InfluxDB, por ejemplo, llegó a 72,4 MiB en la corrida 1 y a 57,1 en la 2.

## 13.6. Recursos durante el corte y la recuperación

Las corridas de A12 muestrearon los recursos con una toma cada 13 s aproximadamente, sin los contadores del cgroup y con capturas de red en marcha. Además, las tres pausas corrieron sobre el mismo despliegue que la detención. Por eso sus valores no se comparan con los de 13.5.
- **Durante el corte:** en la detención de una hora, el máximo muestreado de NATS fue de 68,2 MiB sobre 192 MiB. El mayor valor de NATS durante los cortes fue de 99,3 MiB, en la pausa 1. En la pausa 3, el pico conjunto muestreado de los seis componentes fue de 249,7 MiB sobre 672 MiB, en una toma pedida 147,2 s antes del restablecimiento.
- **Recuperación, escenario 1:** la única toma pedida dentro de la recuperación, 3,2 s después de la orden, encontró a los seis usando 0,658 núcleos y 152,6 MiB, con la persistencia en 0,251 núcleos, prácticamente su cuota de 0,25.
- **Recuperación, escenario 3:** en la toma pedida 5,0 s después de la orden, el núcleo registró 0,243 de sus 0,25 núcleos y el conjunto de los seis, 0,825 núcleos.
- **Recuperación, pausas:** el muestreo no inició ninguna toma en los cerca de 2,5 s que duró cada recuperación, así que el consumo de ese tramo no quedó observado.

Son observaciones puntuales, sin los contadores del cgroup, y no permiten identificar qué limitó la velocidad de recuperación.

## 13.7. Síntesis de la Fase IV

La evidencia de A11 a A13 permite responder los cuatro aspectos señalados por el director:
- **Integridad:** A11 encontró en InfluxDB todas las identidades esperadas en operación normal (11.5). A12 persistió todas las identidades esperadas en cuatro corridas: una detención de una hora y tres pausas de diez minutos. En la saturación, el stream rechazó publicaciones, cada buffer de los adaptadores acumuló hasta su límite y después descartó, y la diferencia con el origen coincidió con los descartes contados (12.3 a 12.6).
- **Tiempos de recuperación:** A12 los midió desde la orden de restablecimiento. La sección 13.4 resume los intervalos observados.
- **Consumo de recursos:** con la carga de A8, la CPU media conjunta representó del 5,4 % al 5,6 % de los dos núcleos presupuestados. El pico conjunto de memoria muestreado fue del 19,5 % al 21,1 % de los 672 MiB. En la corrida 1, el máximo del cgroup de persistencia llegó a 28,8 de 32 MiB, caché incluida (13.5).
- **Extensibilidad:** A11 sumó la fuente MQTT con su adaptador, su mapeo y su contenedor, sin cambiar el código que se compila en el núcleo ni en la persistencia (11.3).

En rendimiento, el pipeline procesó los 60 eventos por segundo previstos, con una latencia media de 65 a 70 ms en régimen nominal (13.3 y 13.4). En observabilidad, durante el corte, los paneles que dependían de InfluxDB quedaron sin datos, mientras el monitoreo de NATS mostró que los mensajes seguían acumulándose. Al volver la base, las métricas del corte aparecieron con su timestamp original (A12, 12.3 y 12.8).

Los resultados valen para la carga simulada de A8 (Sección VIII.B), en una estación x86 con Docker, con las cuotas de A4 aplicadas por software. Docker limita la memoria y el tiempo de CPU, pero no emula el procesador ARM del dispositivo de referencia ni su almacenamiento. Por eso no se afirma que el middleware entre en el CM4: se informa cuánto usó de cada cuota en esta estación.
