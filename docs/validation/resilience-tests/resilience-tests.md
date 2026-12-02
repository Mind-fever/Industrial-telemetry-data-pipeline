# A12. Ensayos de resiliencia e inyección de fallas

## 12.1. Alcance de la actividad

El anteproyecto prevé en la Fase IV "ensayos de resiliencia mediante inyección controlada de fallas e interrupciones en distintos componentes y etapas del pipeline, incluyendo escenarios de pérdida de conectividad, indisponibilidad temporal de servicios y latencia artificial" (Sección VII.B). La Sección VIII.A acota ese perímetro: "Las pruebas se limitan a la inyección controlada de fallas lógicas y cortes temporales del servicio de base de datos para registrar los tiempos de recuperación y observar el comportamiento del sistema ante fallas controladas". Siguiendo VIII.A, A12 ensaya la indisponibilidad de InfluxDB, la base de series temporales del prototipo. La pérdida de conectividad y la latencia artificial no se inyectaron por separado. Se miden las métricas de resiliencia del objetivo específico de la Sección III.B: "porcentaje de mensajes correctamente persistidos, tiempos de recuperación ante fallas y comportamiento del mecanismo de buffering".

Se ensayaron dos formas de falla:
- **Corte temporal:** se detiene el contenedor de InfluxDB y después se lo vuelve a arrancar.
- **Falla lógica:** el anteproyecto no la define. Como interpretación experimental se eligió pausar el contenedor: InfluxDB sigue desplegado, pero no responde.

| Escenario | Falla | Corte pedido | Corridas | Capacidad del stream de telemetría | Buffer por adaptador |
|---|---|---|---|---|---|
| 1 | Detención | 60 min | 1 | 64 MiB | 10.000 lecturas |
| 2 | Pausa | 10 min | 3 | 64 MiB | 10.000 lecturas |
| 3 | Detención, con capacidades reducidas | 10 min | 1 | 4 MiB | 3.600 lecturas |

Los 60 minutos son el corte máximo de diseño fijado en A10, una decisión propia: el anteproyecto no fija una duración. Las capacidades del escenario 3 se redujeron a propósito, para llegar a la saturación dentro del corte. La latencia, la tasa y los recursos los mide A13.

## 12.2. Entorno y procedimiento

Las corridas se hicieron en una sola estación, en proyectos de ensayo separados del entorno principal, con los límites de memoria y CPU de A4, 4.7. Cada corrida observa un conjunto cerrado: los simuladores arrancan recién con el pipeline vacío y todas las capturas listas, y al final se espera a que los adaptadores y el stream se vacíen. Las horas son de la estación (-03:00). La evidencia de cada corrida y su detalle están en el repositorio, junto a este capítulo.

| Qué se observa | Dónde |
|---|---|
| Lo esperado de MQTT | Publicaciones en el broker |
| Lo esperado de Modbus | Lecturas en la entrada del núcleo y, en el escenario 3, también respuestas en la red del adaptador |
| Métricas | Bus de mensajería, para compararlas con InfluxDB |

**Lo persistido** se comprueba al cierre de cada corrida, por identidades y con el criterio de A11 (11.5): cada identidad esperada tiene que estar en InfluxDB con su unidad, su timestamp y su valor. Los tramos (antes, durante y después del corte) se separan por el timestamp del dato, no por el momento de la escritura.

**Los tiempos de recuperación** se miden desde la orden de restablecimiento. La orden, su retorno y la primera respuesta de la base usan el reloj de la estación. El arranque del contenedor y el primer 204 de telemetría usan el de Docker, así que no se ordenan respecto de los anteriores. El alcance de la secuencia objetivo (la última del stream al dar la orden) queda entre dos observaciones consecutivas del piso de confirmación.

**El tablero** se declaró cerrado en los escenarios 2 y 3. En el escenario 1 se abrió solo para tres capturas.

## 12.3. Escenario 1: corte de 60 minutos

El corte efectivo duró 3.604,6 s. A10 dimensionó el stream de telemetría con tres cifras, y A12 midió la cuarta:

| Cifra | Valor | Origen |
|---|---|---|
| Crecimiento proyectado para 1 h | 53,19 MiB | A10, a partir de un corte de 10 minutos con las dos fuentes |
| Capacidad necesaria con el margen | 58,52 MiB | A10: ocupación inicial más 1,10 veces el crecimiento |
| Capacidad configurada | 64 MiB | A10 |
| Pico observado | 55.832.949 B (53,25 MiB), el 83,2 % de la capacidad | A12, desde una ocupación inicial de cero |

El pico quedó apenas por encima del crecimiento proyectado y dentro del margen de diseño. En esta corrida de una hora, con las dos fuentes, la carga observada y el stream vacío al empezar, los 64 MiB alcanzaron, sin rechazos del stream ni descartes en los adaptadores.

**La telemetría.** Al cierre estaban en InfluxDB las 241.680 identidades esperadas (120.870 de Modbus y 120.810 de MQTT), sin puntos sobrantes y con los tres tramos completos: 7.380 identidades tomadas antes del corte, 216.270 durante y 18.030 después.

**Durante el corte.** El tablero lee de InfluxDB: en la captura de 19:29:39 a 19:30:13, sus paneles de estado decían "sin observación", "sin dato" y "sin dato suficiente". El monitoreo de NATS sí respondía: a las 19:29:41, el stream de telemetría tenía 1.410 mensajes y el de métricas 22, y crecían. El historial apareció al volver la base (Figura 12.1).

| Hito | Desde la orden de restablecimiento | Reloj |
|---|---|---|
| Arranque del contenedor de InfluxDB | 691 ms | Docker |
| Retorno de la orden de arranque | 1.383 ms | Estación |
| Primer 204 de telemetría | 1.869 ms | Docker |
| La base vuelve a responder | 2.184 ms | Estación |
| Alcance de la secuencia objetivo | Entre 15.228 y 15.806 ms | Estación |

En unos 15 s, la persistencia confirmó los 216.270 eventos acumulados durante la hora de corte.

![Figura 12.1](2026-12-01_192611-escenario1-stop-60min/tablero-despues-historial.png)

*Figura 12.1. Historial de escritura del tablero de salud, capturado después del corte: fallos de escritura desde las 19:29 hasta las 20:29 y salto de escrituras exitosas al restablecerse la base.*

Es una sola corrida, y no se extrapola a cortes más largos: si un corte supera la capacidad, el stream rechaza publicaciones, que es lo que ensaya el escenario 3.

## 12.4. Escenario 2: tres pausas de 10 minutos

Las tres corridas se hicieron sobre el mismo despliegue, una después de otra, y se informan por separado:

| | Corrida 1 | Corrida 2 | Corrida 3 |
|---|---|---|---|
| Corte pedido y efectivo | 600 s y 603,5 s | 600 s y 603,2 s | 600 s y 603,2 s |
| Identidades persistidas (Modbus más MQTT) | 61.590 de 61.590 (30.810 y 30.780) | 61.560 de 61.560 (30.780 y 30.780) | 61.530 de 61.530 (30.780 y 30.750) |
| Puntos sobrantes e identidades con más de un punto | 0 y 0 | 0 y 0 | 0 y 0 |
| Primer fallo de escritura, desde la orden de pausa | 10.217 ms | 10.568 ms | 10.659 ms |
| Aumento del contador de reentregas | 14.530 | 14.530 | 14.530 |
| Retorno de la orden de reanudar (estación) | 437 ms | 405 ms | 439 ms |
| Primer 204 de telemetría (Docker) | 546 ms | 404 ms | 405 ms |
| La base vuelve a responder (estación) | 993 ms | 945 ms | 976 ms |
| Alcance de la secuencia objetivo | Entre 2.036 y 2.561 ms | Entre 1.985 y 2.516 ms | Entre 2.014 y 2.544 ms |
| Pico del stream de telemetría | 9.297.604 B (13,85 %) | 9.305.464 B (13,87 %) | 9.305.464 B (13,87 %) |

Salvo el primer fallo, los tiempos se cuentan desde la orden de restablecimiento.

**El primer fallo.** En las tres pausas venció el plazo de escritura de la persistencia (10 s, A10). En la detención del escenario 1 fue una conexión rechazada a los 0,420 s, y en la del escenario 3 también venció el plazo, a los 10,608 s: la evidencia no permite atribuir esa diferencia. Lo que no pudo escribir, la persistencia no lo confirma, y JetStream lo vuelve a entregar después de una demora (A10).

**La escritura tardía queda indeterminada.** Una escritura con el plazo vencido puede completarse igual al reanudarse InfluxDB, y sin su log HTTP no se puede ver. Lo que se acredita al cierre es un punto correcto por identidad.

## 12.5. Escenario 3: saturación controlada

Según la Sección VIII.A, la persistencia aprovecha la contrapresión y el *buffering* temporal del bus ante la indisponibilidad de la base, "reduciendo el riesgo de pérdida silenciosa de información en escenarios de falla". El escenario 3 lleva ese mecanismo a su límite: se esperaba que se llenara primero el stream compartido, después el buffer de cada adaptador, y que recién entonces empezaran los descartes, cada uno contado. Con las tasas del escenario 1 (15.485 B/s en el stream y 30 lecturas por segundo por adaptador), 4 MiB se llenan en 270,9 s y 3.600 lecturas en 120 s más.

| Fase, desde la orden de detención | Previsto | Modbus | MQTT |
|---|---|---|---|
| Primer 503 por stream lleno (log del núcleo) | 270,9 s | 270,8 s, el primero del stream compartido | 271,5 s |
| Crecimiento de las lecturas pendientes | 30 por segundo | 30,0 por segundo entre 282,7 y 382,7 s | 30,0 por segundo entre 283,4 y 383,4 s |
| Primer intervalo con descartes | 390,9 s | Entre las muestras de 382,7 s (0) y 392,7 s (35) | Entre las muestras de 383,4 s (0) y 393,4 s (60) |
| Hasta la primera muestra sin lecturas pendientes, desde la orden de restablecimiento | | 18.877 ms | 19.513 ms |

Los contadores de los adaptadores se leen cada 10 s: por eso el primer descarte es un intervalo y el vaciado se da hasta la primera muestra en cero.

![Figura 12.2](2026-12-02_025511-escenario3-saturacion-4mib-buffer3600-600s/figura-saturacion.png)

*Figura 12.2. Escenario 3, en minutos desde la orden de detención: ocupación del stream de telemetría, lecturas pendientes de cada adaptador y aumento de descartadas, con sus capacidades y las dos órdenes. Las series de los dos adaptadores casi coinciden.*

**La recuperación.** La base volvió a responder a los 1.419 ms de la orden, el primer 204 de telemetría llegó a los 2.023 ms y el piso de confirmación alcanzó la secuencia objetivo entre los 4.540 y los 5.062 ms. El núcleo registró cuatro rechazos por stream lleno después del primer 204 de telemetría: la escritura en InfluxDB ya se había reanudado mientras algunas publicaciones nuevas todavía recibían un 503. Esas lecturas se reintentaron y terminaron persistidas.

El porcentaje de este escenario no se compara con el de los otros: la saturación se forzó, y mostró el comportamiento de diseño de A4, contrapresión hasta el adaptador y descarte contado. La diferencia entre las lecturas de origen y las persistidas fue de 12.905, igual a la suma de los 6.455 descartes Modbus y los 6.450 descartes MQTT.

## 12.6. Balance por fuente y pérdida posterior al restablecimiento

**Dos denominadores.** El porcentaje de A11 cuenta MQTT desde el broker y Modbus desde la entrada del núcleo, el primer lugar donde se observa la identidad Modbus. En la saturación da 48.655 identidades de 55.105 (88,295 %). Pero una lectura Modbus descartada por el adaptador nunca llega al núcleo y tampoco entra en ese denominador. Por eso, en este escenario se capturaron además las respuestas Modbus en la red del adaptador: desde el origen de las dos fuentes se persistieron 48.655 lecturas de 61.560 (79,037 %).

| Fuente | Origen | Lecturas en el origen | Correctas en InfluxDB | Descartadas por el adaptador | Rechazadas |
|---|---|---|---|---|---|
| `modbus-01` | 1.026 respuestas completas en la red del adaptador, 30 lecturas cada una | 30.780 | 24.325 | 6.455 | 0 |
| `mqtt-01` | 10.260 mensajes en el broker, 3 lecturas cada uno | 30.780 | 24.330 | 6.450 | 0 |
| Total | | 61.560 | 48.655 | 12.905 | 0 |

En MQTT, las faltantes se identifican una por una y su cantidad coincide con el aumento de descartadas, aunque el contador no dice cuáles. En Modbus, los descartes se cuentan pero no se pueden asignar a identidades: la lectura descartada nunca llegó a tener un evento.

**La pérdida no termina en la orden de restablecimiento.** En MQTT se identificaron al menos 60 faltantes posteriores a la orden, aun con el margen entre el reloj de la estación y el de Docker. En Modbus, el recuento de ese tramo depende de ese margen.

## 12.7. Métricas durante el corte y reentregas

| Escenario | Pico del stream de métricas (16 MiB) | Muestras en el bus y en InfluxDB, ventana de captura del bus | Muestras de contadores por serie durante el corte |
|---|---|---|---|
| 1 | 1.100.021 B (6,557 %) | 5.006 y 5.006 | 360 o 361, sin ausencias |
| 2, corrida 1 | 183.813 B (1,096 %) | 1.406 y 1.406 | 60 o 61, sin ausencias |
| 2, corrida 2 | 183.875 B (1,096 %) | 1.408 y 1.408 | 60, sin ausencias |
| 2, corrida 3 | 183.972 B (1,097 %) | 1.408 y 1.408 | 60, sin ausencias |
| 3 | 185.780 B (1,107 %) | 1.406 y 1.406 | 60 o 61, sin ausencias |

**Las métricas del corte.** Durante el corte, las muestras de métricas esperaron en su stream, que conservó espacio en todos los escenarios. La captura del bus cubrió todo el corte. Al cierre, cada muestra capturada estaba en InfluxDB con el mismo timestamp y los mismos valores, sin muestras de más en el intervalo comprobado, y ninguna serie de contadores tuvo ausencias durante el corte.

**Las reentregas no duplicaron puntos.** El contador de reentregas de la persistencia aumentó 217.330 en el escenario 1, 14.530 en cada pausa y 36.500 en el escenario 3. Cuenta entregas, no eventos: un mismo evento puede sumar varias. Las reentregas ocurrieron también durante el corte: en el escenario 1, el contador ya marcaba 216.330 antes de la orden de restablecimiento. Al cierre, ninguna identidad tenía más de un punto en InfluxDB, y en los escenarios 1 y 2 cada identidad esperada tenía un punto correcto. Una reentrega cae sobre el mismo punto, porque InfluxDB identifica el punto por la medición, las etiquetas y el timestamp (A4, 4.6). El resultado vale para el conjunto observado, no para cualquier condición.

## 12.8. Síntesis y límites

En las cinco corridas, la persistencia no confirmó lo que no pudo escribir y JetStream lo volvió a entregar, también durante el corte. Al cierre, ninguna identidad tenía más de un punto. En el corte de una hora, con las dos fuentes y el stream vacío al empezar, los 64 MiB alcanzaron y se persistió todo. En las tres pausas también se persistió todo, en cada corrida por separado. En la saturación, el stream rechazó, cada adaptador acumuló hasta su límite y después descartó, y la diferencia con el origen coincide con los descartes contados. MQTT acredita además pérdida posterior a la orden de restablecimiento. Las métricas tomadas durante el corte llegaron a InfluxDB con su timestamp original.

La conclusión alcanza a la indisponibilidad de InfluxDB ensayada, con la pausa como interpretación propia de la falla lógica, una corrida en los escenarios 1 y 3 y tres en el 2, y la carga y las capacidades de cada escenario. Los datos son simulados (Sección VIII.B), en una sola estación con Docker sobre x86, no en el dispositivo de referencia (A4, 4.7).
