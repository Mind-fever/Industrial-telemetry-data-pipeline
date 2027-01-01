# Cómo se mide en la v2

Vale para esta etapa y las que sigan. Se escribió el 1/1/2027, después de un error: en la 004, la prueba corta ya mostraba un perfil con el 58 % de la CPU cuando la regla pedía 90, y la cola
siguió igual. Se medía 27 veces algo que no podía responder la pregunta. La prueba corta miraba que los datos existieran, no que sirvieran.

## La regla

Antes de cualquier medición larga:

1. **Una prueba corta con contenedores reales, evaluada con las mismas reglas que la medición.** Si un dato no cumple lo que la conclusión necesita, se detiene sola.
2. **Cada regla nueva se corre primero contra todas las corridas guardadas** que tengan el dato, no solo las que la motivaron. Se informa qué marca en cada una.
3. **Dos controles:** uno que tiene que dar que sí y otro que tiene que dar que no. Una regla que nunca dijo que no todavía no se probó.
4. **Un revisor aparte lee el diseño** antes de medir, con una sola tarea: encontrar cómo esta medición podría salir completa y no responder la pregunta.

Los criterios se escriben antes de medir y no se cambian al ver los resultados.

## La 003 y la 004, revisadas con esta regla

Ningún número cambia. Lo que cambia es cuánto respalda cada conclusión.

| Conclusión | De qué depende, y no se comprobó | Qué se hace |
|---|---|---|
| **No se perdió ningún evento** (003 y 004) | La comparación dio cero en las 72 corridas que la tienen. Con una base real nunca tuvo que encontrar algo mal: eso solo se probó con datos inventados | La próxima prueba corta compara contra un evento de más, que nunca se envió: tiene que dar uno que falta |
| **Cero duplicados** (004, corte) | InfluxDB guarda un solo punto por identidad. Una entrega repetida cae encima, así que contar puntos no puede mostrar duplicados | Es cierto de la base, por cómo funciona. No muestra que no haya repetidos antes, y los hubo: se informan como entregas repetidas |
| **El tope de 2.800 es del generador** (004) | Las comprobaciones que no pasaron son una sola de cada una. La de 4.800 con demora se pasó por 5 ms (105 contra 100). Las dos tuvieron picos de CPU de la notebook | La regla se aplicó bien y el tope queda. No se sabe si es el máximo del generador: se dice "no pasó la comprobación" |
| **Cada evento cuesta un 30 % menos a 2.400 que a 600** (004) | En las 6 corridas de 2.400 con 1,00 en el núcleo, NATS tuvo la cuota llena todo el tiempo. Son dos puntos medidos en situaciones distintas | La cuenta vale para esas condiciones. No se puede usar para decir cuánto gastaría con NATS holgado |
| **Prender el perfil casi no altera** (004) | Se midió con 100 muestras por segundo, de las que llegaba la mitad | Vale para esos perfiles. A 20 se vuelve a medir |
| **NATS frenado causó la falla de 2.400** (004) | La regla "NATS frenado" se miró en 15 corridas y no en todas. En las demás aparece en las 6 de 1,00 a 2.400, que se sostienen | Estar frenado, solo, no alcanza. Se corrigió en la [005](005-freno-de-nats/spec.md) |
| **El tope del recolector de Go sería de 1 núcleo en NATS** (004, hipótesis) | Supone 2 hilos de Go. El único dato guardado dice 12, y en esas corridas no se registró | Corregido en la 004. La 005 lo lee en cada corrida |
| **La notebook no estaba exigida** durante la falla (004) | La CPU se lee cada 5 s: un pico más corto puede no verse | Queda como "no se vio", no como "no hubo" |
| **Un pico de la notebook explica una falla** (regla de la 003) | De las 72 corridas con ese dato, 8 tienen picos de más del 85 %, y 5 de esas son corridas que se sostuvieron | Coincidir con un pico no prueba la causa. La 003 ya lo decía |

Lo que no depende de nada de esto: las capacidades confirmadas (1.200 y 2.800), la latencia con cada espera y el tiempo hasta ponerse al día después del corte.

## Las reglas nuevas, contra todo lo guardado

| Regla | Contra qué se corrió | Qué marca |
|---|---|---|
| Perfil completo: entre 90 y 110 % del cgroup | Los 19 perfiles guardados | Los 19 incompletos: 44 a 62 %. El de la prueba corta, 58 % |
| NATS frenado, sola | Las 81 corridas con cgroup, de 95 | 8: `limite-2400-r1`, las 6 de 1,00 a 2.400 y la prueba corta con 1,00. Siete se sostienen |
| NATS frenado y más de 1 s de envíos sin salir, en el mismo tramo | Las 72 que tienen las dos cosas. Las otras usan los adaptadores o no tienen a NATS | 1: `limite-2400-r1` |
| Más de 1 s de envíos sin salir, sola | Las 86 con envíos por segundo | 2: `limite-2400-r1` y `a1-1600-r1` (003), que también falló y tenía a NATS frenado en el 6 % de los períodos. La que sigue llega a 0,82 s (`a1-1200-r1`), así que el margen es chico |

El reparto conocido del programa de prueba es una regla sin nada guardado contra lo que correrla: se prueba con sus dos controles.

## Qué encontró el revisor

Leyó las dos mediciones que siguen, antes de correrlas. Lo más importante:

- **Perfiles:** los tiempos de la prueba corta hacían que ninguna corrida fuera válida, y los de la larga, que una de cada tres no lo fuera. Las pruebas no lo veían porque inventaban ese dato. Ahora lo calculan de verdad.
- **005:** la cuenta del recolector suponía 2 hilos en NATS, y el único dato guardado dice 12. Podía haber culpado al recolector en corridas sanas.
- **005:** el control que tenía que dar que no, no podía dar otra cosa.
