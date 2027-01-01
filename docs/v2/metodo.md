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

**Lo que se aprendió el 1/1/2027:** un perfil que registra casi toda la CPU puede repartirla mal. Hay que probar las dos cosas, con un programa del que se sepa el reparto. Y lo que se confirma en un programa chico no vale para
el núcleo hasta medirlo en el núcleo.

## Comparar la CPU de dos corridas

**La CPU de dos corridas se compara solo si la velocidad de la máquina fue parecida.** En la 004, el mismo trabajo llegó a costar casi 3 veces más tiempo de CPU dentro de una corrida. La notebook tiene núcleos rápidos y lentos,
y no quedó registrado dónde corrió cada cosa.

Se comprueba con un servicio que haga **el mismo trabajo por evento en las dos corridas**. Por ejemplo, el núcleo cuando solo cambia la espera de la persistencia. Lo que cuesta un evento en ese servicio dice cómo anduvo la máquina:

1. **Que no haya llenado su cuota.** Con la cuota llena, la CPU por evento es la cuota dividida por la carga: parece estable siempre.
2. **Adentro de cada corrida,** los tramos lentos cuestan hasta 1,25 veces lo que los rápidos, sin contar el 10 % de cada punta (con menos de 10 tramos cuentan todos). Si no, esa corrida queda afuera.
3. **Entre corridas,** con al menos 2 de cada lado, la más cara cuesta hasta un 5 % más que la más barata.

**Con cargas distintas no se puede.** Ningún servicio hace el mismo trabajo por evento, porque con más carga van más eventos juntos. Hace falta un programa aparte que haga siempre la misma cuenta mientras se mide. Está hecho para la 005 ([`testigo-velocidad`](../../cmd/testigo-velocidad/main.go)) y falta probarlo.

El 1,25 y el 5 % se eligieron mirando las corridas guardadas: sirven para revisarlas, y falta probarlos con una medición nueva. Si no se puede comparar, la diferencia que se vio se puede informar, pero no atribuir a lo que se cambió. Lo calcula [`velocidad.py`](../../ensayos/capacidad/velocidad.py):

```powershell
python ensayos/capacidad/velocidad.py --servicio nucleo --unas corte-100ms --otras corte-20ms
```

Todo lo que comparaba CPU entre corridas, con esta regla:

| Comparación | Servicio de referencia | Resultado | Se sostiene |
|---|---|---|---|
| Costo por evento a 600 y a 2.400 (004) | Ninguno | Cargas distintas. A 600, los tramos lentos costaron 1,8 a 2,1 veces lo que los rápidos | **No** |
| CPU de más con 20 ms, en el corte: 0,040 (004) | Núcleo | Costó 934 y 947 µs con 100 ms, y 738 a 743 con 20. La diferencia sigue a la espera: desaparece con la base apagada | **Como lo que usó en esta notebook.** No como el trabajo de más que hace |
| CPU de más con 20 ms, a 60 ev/s: 0,048 (003) | Núcleo | Quedan 2 corridas de cada lado, de 376 a 405 µs: 7,8 % | **Como promedio.** Entre corridas va de 0,043 a 0,056: no asegura que quede debajo de 0,05 |
| CPU de más con 50, 20 y 10 ms, a 600 ev/s: 0,101, 0,134 y 0,179 (003) | Núcleo | Llenó la cuota con las tres esperas, y es una corrida de cada una | **No se puede comprobar.** Se informa como una sola corrida |
| CPU con el perfil y sin él, a 2.400 (004) | Persistencia | De 92 a 94 µs: 2,7 % | **Sí:** 0,8 % |
| CPU del núcleo a 600 en dos etapas: 0,22 a 0,25 contra 0,18 a 0,19 (003, "sin explicar") | Ninguno | El costo a 600 cambia mucho adentro de una corrida | **No.** Puede ser lo mismo que en la 004 |
| CPU con el perfil y sin él, a 600 (004) | Persistencia | Las 6 corridas cambiaron adentro | **No** |

Los números originales de la 003 quedan como están en sus resultados. Lo que usó cada servicio de su cuota, en una corrida, es una medida directa y no cambia. Tampoco cambian las capacidades ni la latencia.

## La 003 y la 004, revisadas con esta regla

Ningún número medido cambia. Lo que cambia es qué se puede concluir con cada uno.

| Conclusión | De qué depende, y no se comprobó | Qué se hace |
|---|---|---|
| **No se perdió ningún evento** (003 y 004) | La comparación dio cero en las 72 corridas que la tienen. Con una base real nunca tuvo que encontrar algo mal: eso solo se probó con datos inventados | La próxima prueba corta compara contra un evento de más, que nunca se envió: tiene que dar uno que falta |
| **Cero duplicados** (004, corte) | InfluxDB guarda un solo punto por identidad. Una entrega repetida cae encima, así que contar puntos no puede mostrar duplicados | Es cierto de la base, por cómo funciona. No muestra que no haya repetidos antes, y los hubo: se informan como entregas repetidas |
| **El tope de 2.800 es del generador** (004) | Las comprobaciones que no pasaron son una sola de cada una. La de 4.800 con demora se pasó por 5 ms (105 contra 100). Las dos tuvieron picos de CPU de la notebook | La regla se aplicó bien y el tope queda. No se sabe si es el máximo del generador: se dice "no pasó la comprobación" |
| **Cada evento cuesta un 30 % menos a 2.400 que a 600,** y 4 veces la carga usa 2,8 veces la CPU (004) | A 600, el costo de un evento cambió casi 3 veces adentro de las corridas, a la vez en tres servicios. Además, a 2.400 NATS tuvo la cuota llena todo el tiempo | Se sacó. No se puede separar el efecto de la carga del de la máquina |
| **20 ms cuesta 0,040 núcleos más en el corte** (004) | Con 20 ms, el mismo trabajo del núcleo costó un 21 % menos | El número queda como lo que se vio en esta notebook, con esa aclaración |
| **Prender el perfil casi no altera** (004) | Se midió con 100 muestras por segundo, de las que llegaba la mitad | Vale para esos perfiles y, en la CPU, solo a 2.400. Con perf se vuelve a medir |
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

Volvió a leer las dos, ya programadas, el 1/1/2027. Todo esto está corregido, y falta verlo con contenedores:

- **005:** los frenos de más de 30 s dejaban la corrida como inválida, porque el generador dejaba de enviar. Se iban a descartar justo los peores.
- **005:** si perf fallaba en una corrida que también fallaba por atraso, contaba como una corrida sin frenos.
- **005:** si NATS moría dos veces con la memoria baja, se perdían también las comparaciones entre 192 y 384.
- **005:** con algo roto, la noche gastaba todas las corridas en minutos y no se podían repetir.
- **Las dos:** perf miraba cada 5 ms justos, dos veces por tic, y podía caer siempre en los mismos momentos. Ahora es cada 4,7.
