# 004. Resultados

Ensayos del 31/12/2026 y el 1/1/2027, con las reglas de la [spec](spec.md). Una se cambió antes de medir la pregunta 1 pero después de ver datos: la del atraso del
generador, explicada abajo. Commit medido: `8ddc3dd`.
Son 45 corridas, todas válidas: 6 del generador, 6 de la pregunta 1, 27 de la 2 y 6 de la 3. De las 39 con el sistema, 38 se sostuvieron y una falló. La prueba corta no cuenta.
Todas las tablas están en [tablas.md](../../../ensayos/capacidad/resultados-004/tablas.md), y los datos crudos de cada corrida, al lado.

**En corto:**

1. **No se encontró el límite.** Con 0,50 de CPU en el núcleo sostuvo **2.800 ev/s en 3 de 3 corridas**, la última de 15 minutos, pero a **2.400 falló 1 de 3**. No se probó más
   arriba porque el generador no daba para más en esta notebook: ese tope es suyo, no del sistema.
2. **No se sabe en qué gasta CPU el núcleo.** Los 18 perfiles quedaron incompletos, y a 20 muestras por segundo tampoco alcanzó. Tampoco se sabe si un evento cuesta menos con más carga: a 600, lo que cuesta cambió casi 3 veces mientras se medía.
3. **La espera de 20 ms aguantó el corte de 10 minutos** en 3 de 3 corridas, sin pérdidas ni duplicados. En esta notebook usó 0,040 núcleos más que 100 ms,
   pero ese número no dice cuánto trabajo de más hace.

**Corregido el 1/1/2027:** acá decía que con 4 veces la carga usaba 2,8 veces la CPU. La cuenta está bien, pero no se puede atribuir a la carga. Está explicado en la pregunta 2.

En las 39 corridas no faltó, sobró ni cambió un evento, tampoco en la que falló.

![Corridas a cada carga, y tiempo hasta ponerse al día después del corte](../../../ensayos/capacidad/resultados-004/figura.png)

## Qué se midió

- **Del núcleo en adelante.** Un generador manda las lecturas por HTTP directo al núcleo, sin los adaptadores.
- **Dónde:** una notebook x86 con Docker, enchufada y con InfluxDB como base. El generador corre en la misma notebook.
- **Qué cambia de la 003:** en las preguntas 1 y 2, el generador tiene hasta 256 peticiones a la vez, y no 64.

## El generador

| Carga | Demora del receptor | Atraso máx., primeros 20 s | Atraso máx., después | Reintentos | CPU de la notebook, mayor mediana de un minuto | Pasa |
|---|---|---|---|---|---|---|
| 6.000 | inmediata | 11 ms | 52 ms | 0 | 37 % | sí |
| 6.000 | 30 ms | 114 ms | **447 ms** | 0 | **64 %** | no |
| 4.800 | inmediata | 12 ms | 74 ms | 0 | 29 % | sí |
| 4.800 | 30 ms | 79 ms | **105 ms** | 0 | 23 % | no |
| 3.600 | inmediata | 4 ms | 28 ms | 0 | 22 % | sí |
| 3.600 | 30 ms | 62 ms | 34 ms | 0 | 22 % | sí |

Carga máxima del ensayo: 2.880 ev/s, así que la pregunta 1 terminó en el escalón de 2.800. A 6.000, el atraso de más de 100 ms va del segundo 32 al 37, y la notebook
marcó 99 y 98 % de CPU en los segundos 31 y 36. La comprobación no se repitió.

La regla del atraso se cambió el 31/12/2026, después de ver una primera comprobación y antes de medir la pregunta 1. Con la anterior, la carga máxima daba 2.880 ev/s, igual que ahora.
El motivo está en la [spec](spec.md#primero-el-generador-y-la-notebook), y esas corridas, en `ensayos/capacidad/resultados-004/generador-regla-anterior/`. No se cuentan acá.

## Pregunta 1. El primer límite

Núcleo con 0,50 de CPU; el resto, los límites de la tesis.

| ev/s | Corridas | Resultado | p95 | CPU del núcleo, de su cuota | Memoria de NATS, máx. |
|---|---|---|---|---|---|
| 2.400 (control) | 3 de 10 min | **falló 1 de 3** | 153 ms la que falló; 140 y 140 ms | 98 a 99 % | 87 a 94 % |
| **2.800** | 2 de 10 min y 1 de 15 | **confirmado, 3 de 3** | 151 a 153 ms | 98 % | 88 a 94 % |
| 3.200, 4.000 y 4.800 | ninguna | no se probó: tope del generador | | | |

- **Escalón que falló dos veces:** ninguno. Por eso no se buscó la causa.
- **Capacidad confirmada, 3 de 3:** 2.800 ev/s, casi 47 veces la carga nominal.
- **Escalón inestable:** 2.400. Los dos resultados van juntos: que 2.800 esté confirmado no quita que una corrida con menos carga falló.

### La falla de 2.400

Fue la primera corrida, `limite-2400-r1`. Falló por un atraso de 7,7 s (se admite 1 s) y 1.018 reintentos (se admiten 144).

- **Qué pasó:** entre los segundos 303 y 314, NATS no confirmó a tiempo y el núcleo respondió 503. El generador reintentó y los 1.440.000 eventos quedaron guardados, sin repetidos.
- **NATS, entre 303,7 y 308,7:** usó toda su cuota (0,50) y estuvo frenado en los 50 períodos de ese tramo, aunque casi no entraban eventos. Tenía 167,8 MiB de memoria sin caché.
  Su `GOMEMLIMIT`, desde el que Go libera memoria con más insistencia, es de 172 MiB.
- **La notebook no estaba exigida:** 44 % de CPU en el segundo 305 y 9 % en el 311.

**Hipótesis, no probada:** el recolector de memoria de Go trabajó sin parar cerca de ese límite y dejó a NATS sin CPU. Go reduce ese riesgo [limitando el recolector](https://go.dev/doc/gc-guide#Memory_limit) a cerca del
50 % de la CPU, pero lo calcula sobre los hilos que usa y no sobre la cuota. **Corregido el 1/1/2027:** acá decía que con dos hilos sería 1 núcleo. El número de hilos no se había comprobado. El único dato
guardado, de la misma imagen de NATS con la misma cuota ([`varz.json`](../../../cmd/persistencia/testdata/varz.json)), dice 12. Con 12 el tope sería de 6 núcleos: en la práctica, no protege a NATS. En estas corridas no se registró.

**En contra:** `limite-2400-r2` y `limite-2800-r3` llegaron a 179,6 MiB y se sostuvieron, sin un solo tramo así. La cercanía al límite, sola, no alcanza para explicar la falla.
No hay un perfil de NATS ni un registro de su recolector, y su log no dice nada en ese momento.

## Pregunta 2. La CPU del núcleo

### Si se repite lo de la 003

Cuota llena en las cuatro combinaciones, con 256 lugares: sí, en las 3 corridas de cada una.
Si el perfil se usa para explicar la 003: no, porque está incompleto.

### En qué gasta: sin respuesta

La regla pide que el perfil sume al menos el 90 % de la CPU que contó el cgroup. Ninguno llegó:

| Cuota y carga | CPU que registró el perfil |
|---|---|
| 0,25 a 1.600 | 44 a 47 % |
| 0,25 a 2.400 | 44 a 46 % |
| 0,50 a 1.600 | 51 a 53 % |
| 0,50 a 2.400 | 52 a 53 % |
| 1,00 a 600 | 55 a 62 % |
| 1,00 a 2.400 | 57 a 58 % |

El reparto por grupos está en las tablas, marcado como incompleto, y no se usa para concluir. La prueba corta ya mostraba el problema y no se vio antes de lanzar la cola.

Tener el perfil prendido alteró poco: hasta 2,6 % el p95, y 0,8 % la CPU a 2.400 con 1,00. Es menos del 5 % de la regla. A 600 la CPU dio 2,2 % más, pero lo que cuesta un evento cambió
mucho adentro de las 6 corridas y esa diferencia no se puede usar.

### Por qué falta casi la mitad

**Confirmado en un programa chico, el 1/1/2027:** el reloj del kernel de WSL2 es muy lento para un programa que corre de a ratos cortos. **En el núcleo explica una parte, no todo.**

- Go pide una muestra cada 10 ms de CPU de cada hilo ([`setThreadCPUProfiler`](https://go.dev/src/runtime/os_linux.go)).
- Linux revisa esos contadores solo en cada tic del reloj, sobre el hilo que está corriendo ([`update_process_times`](https://github.com/microsoft/WSL2-Linux-Kernel/blob/linux-msft-wsl-5.15.167.4/kernel/time/timer.c)). Si vencieron varios avisos,
  manda uno solo y los demás los anota como excedidos ([`bump_cpu_timer`](https://github.com/microsoft/WSL2-Linux-Kernel/blob/linux-msft-wsl-5.15.167.4/kernel/time/posix-cpu-timers.c)). Go cuenta una muestra por aviso.
- El kernel de WSL2 trae [100 tics por segundo](https://github.com/microsoft/WSL2-Linux-Kernel/blob/linux-msft-wsl-5.15.167.4/arch/x86/configs/config-wsl): uno cada 10 ms, lo mismo que pide Go.

Un hilo que corre sin parar recibe todas sus muestras. Los del núcleo corren de a ratos cortos: algunos intervalos tienen varios tics y otros ninguno, y se pierden muestras. Si los
tics caen al azar, la cuenta da 63 %. Se acerca al 55 a 62 % con la cuota sin llenar, pero no lo explica entero ni explica por qué con la cuota llena falta más.

Los perfiles guardados no alcanzaban para confirmarlo, porque no dicen de qué hilo es cada muestra. Hizo falta otra prueba.

### La prueba de los perfiles

Se corrió el 1/1/2027, de 7:07 a 8:14, con los criterios de más abajo escritos antes. Commit medido: `cec1767`. Los datos están en [perfil-tic](../../../ensayos/capacidad/resultados-004/perfil-tic/resumen.md) y en `perfil-nucleo`.

**El programa chico, parte de la CPU que registró el perfil de Go en las 3 corridas:**

| Forma | Muestras por segundo | Sin cuota | 0,25 | 0,50 |
|---|---|---|---|---|
| Sin parar | 100 | 99,5 a 99,6 % | 98,0 a 98,2 % | 98,5 a 98,8 % |
| De a ratos | 100 | **65,1 a 67,2 %** | **54,8 a 55,6 %** | 61,7 a 69,3 % |
| De a ratos | 20 | 98,7 a 99,8 % | 97,0 a 98,1 % | 98,8 a 99,4 % |
| Sin parar | 20 | 99,8 % | 98,6 a 98,9 % | 99,3 a 99,4 % |
| Por fases | 20 | No se corrió | 98,5 a 98,6 % | 99,3 a 99,4 % |

**El núcleo, una corrida de cada una:**

| Cuota y carga | Muestras por segundo | Registró |
|---|---|---|
| 0,25 a 2.400 (control, tenía que dar menos de 90) | 100 | 48,0 % |
| 1,00 a 2.400 | 20 | **89,2 %** |
| 1,00 a 600 | 20 | **86,7 %** |

Qué se concluye:

1. **La causa es el tic, en el programa chico.** Cumple los tres criterios: sin parar registra casi todo, de a ratos pierde un tercio, y a 20 muestras por segundo lo recupera.
2. **El núcleo no se puede perfilar así.** A 20 mejora mucho (en la 004 daba 55 a 62 %), pero no llega al 90 en ninguna de las dos cargas. Por 0,8 puntos en una, y la regla no se cambia.
3. **Con 0,25, un perfil completo repartió mal.** "Por fases" registró el 98,5 % de la CPU, y aun así le dio 0 % a una función que tenía el 3,8, y 16 a una que tenía 8,5. El perfil mira siempre en el mismo momento de cada
   vuelta. **Registrar toda la CPU no alcanza: hay que probar también el reparto.**
4. **Con 0,50 no se concluye.** "De a ratos" no llenó la cuota en todas las corridas (usó de 0,42 a 0,50). "Por fases" sí la llenó y también repartió mal: 0 a 0,5 % contra 8,4.
5. **Con la cuota llena falta más,** como en la 004: de a ratos a 100, 55 % contra 66. No es la cuota sola, porque sin parar no se pierde nada. Por qué pasa no se sabe.
6. **Con 0,25 y 0,50 el núcleo no se midió a 20,** por los puntos 3 y 4.

**Corregido:** el programa decía que, confirmado el tic, "el núcleo se podría perfilar a 20 por segundo". Era una conclusión sobre el núcleo sacada de otro programa, y el núcleo dio que no. Ahora dice solo lo del programa chico.

**Por qué al núcleo le falta más que al programa chico: no se sabe.** Una hipótesis, sin probar: el núcleo reparte su trabajo en ratos mucho más cortos y entre más hilos, y cada hilo lleva su propia cuenta. La comprobación de
salud también gasta CPU que el cgroup cuenta y el perfil no ve. Pero ese gasto es parecido con las dos cargas, y lo que falta no: unos 0,036 núcleos a 600 y 0,078 a 2.400. Si perf registra casi todo en el núcleo, lo que falta
se pierde en el perfil de Go.

### Los criterios, como se escribieron antes de correrla

Busca un perfil en el que se pueda confiar y, con ese, en qué gasta CPU el núcleo. Sigue el [método](../metodo.md).

#### Parte 1. Por qué faltan muestras

Un programa chico en Go, en un contenedor sin el middleware y sin límite de CPU, gasta CPU de dos formas: sin parar y de a ratos de menos de 1 ms. Se perfila cada una a 100 y a 20 muestras por segundo,
3 veces de 60 s, y se compara con su cgroup. También se lee cuántos tics usa el kernel que está corriendo.

| Resultado | Qué dice |
|---|---|
| Sin parar a 100, 90 % o más; de a ratos a 100, entre 55 y 75 %; de a ratos a 20, 90 % o más | Confirma la causa. El núcleo se podría perfilar a 20 por segundo |
| De a ratos a 100, 90 % o más | La descarta |
| De a ratos a 20, también menos de 90 % | El tic no alcanza como explicación |
| Sin parar a 100, menos de 90 % | El problema es otro, del perfil o del cgroup |

Cada fila se exige en las 3 corridas. Si los resultados no entran en ninguna, por ejemplo de a ratos entre 75 y 90 %, no se concluye.

#### Parte 2. Con la cuota llena

Lo mismo con 0,25 y con 0,50 de CPU, porque en la 004 con la cuota llena faltaron más muestras (44 a 53 %) que sin llenarla (55 a 62 %). Son 30 corridas de 60 s.

El programa reparte su CPU entre tres funciones y cuenta cuánto le da a cada una: cerca de 70, 20 y 10 %. Así se sabe también si el perfil reparte bien. Uno completo puede mentir: la cuota se repone cada
100 ms, que son justo 10 tics, y el perfil podría mirar siempre el mismo momento. Para eso hay una tercera forma, **por fases**, que después de cada freno hace siempre lo mismo en el mismo orden. Va solo a 20.

| Qué se mira, para cada cuota | Qué dice |
|---|---|
| El programa no usó el 95 % de la cuota en alguna corrida | La cuota no se llenó: no se concluye |
| De a ratos a 100, las 3 corridas registran menos que las 3 sin cuota | Se reproduce lo de la 004. Si no, queda sin explicar |
| Sin parar a 100: las 3 con menos de 90 %, o las 3 con 90 % o más | La cuota sola hace perder muestras, o no |
| A 20, las 3 registran entre 90 y 110 %, y las 3 juntas dan el reparto con 5 puntos de error o menos. Las tres formas | A 20 el perfil sirve con esa cuota |

**Qué se mide del núcleo depende de esto.** Si a 20 no sirve sin cuota, no se mide. Si no sirve con 0,25 o con 0,50, esa cuota se saltea y se mide el resto: la pregunta principal es con 1,00. No hace falta que la
parte 1 confirme la causa.

#### Parte 3. En qué gasta CPU el núcleo

El núcleo, a 20 por segundo, en las seis combinaciones de la 004: 18 corridas con perfil y 9 sin él. Cambia la duración: 290 s en vez de 180, con un perfil de 210 s en vez de 90.

| Cuota y carga | Muestras en 90 s | en 210 s |
|---|---|---|
| 0,25 a 1.600 y a 2.400 | 450 | 1.050 |
| 0,50 a 1.600 y a 2.400 | 895 | 2.090 |
| 1,00 a 600 | 460 | 1.070 |
| 1,00 a 2.400 | 1.295 | 3.020 |

| Error con 0,25 de CPU | 90 s | 210 s |
|---|---|---|
| Un grupo del 10 %, en una corrida | 4,2 puntos | 2,7 |
| Un grupo del 10 %, con las 3 juntas | 2,4 | 1,6 |
| Diferencia entre uno del 40 y uno del 30 %, en una corrida | 11,5 | **7,6** |

Es el error del 95 %, agrandado una vez y media porque las muestras no son independientes. Ese agrandado es una estimación: si las 3 corridas se separan más, se usa esa separación. **Con 90 s no alcanza**
para distinguir 10 puntos entre dos grupos en una corrida. Con 210, sí.

| Resultado | Qué se concluye |
|---|---|
| Un perfil registra menos del 90 % o más del 110 %, o una corrida no vale dos veces seguidas | Esa combinación de cuota y carga queda sin conclusión, y lo que le falta no se mide. Las demás siguen |
| Ninguna combinación queda completa | No se sabe en qué gasta el núcleo, y hace falta otra herramienta |
| Un grupo es el mayor en las 3, y le saca al segundo más que los dos errores sumados | Es en lo que más gasta, para esa cuota y carga |
| Cualquier otra cosa | No se distingue cuál gasta más. Se informa cada grupo con su error |

**Al lado va cuánto de todo eso son llamadas al sistema operativo.** Los grupos dicen para qué se gasta y esto dice en qué. En los perfiles incompletos de la 004 eran 57 a 63 % de lo registrado, repartido entre HTTP,
NATS y el planificador: decir solo "HTTP" lo taparía.

Con 0,25 a 1.600 lo más probable es que no se distinga: en la 004, HTTP y NATS salieron casi iguales.

**Cambiado el 1/1/2027, antes de medir:** la regla decía que el primer perfil fuera de rango detenía toda esta parte. Cada combinación es una pregunta aparte, y la principal es la de 1,00: ahí la cuota no
frena al núcleo. Una falla con 0,25 no tiene por qué dejarla sin medir.

Las demás reglas son las de la 004: si prender el perfil cambia más del 5 % el p95 o la CPU, se informa al lado. La CPU se compara solo si la [velocidad de la máquina](../metodo.md#comparar-la-cpu-de-dos-corridas)
fue parecida. El reparto de un perfil no depende de eso: compara grupos dentro de la misma corrida.

#### Antes de cada parte, su prueba corta

Con contenedores reales y las mismas reglas. Si algo no pasa, se detiene. La excepción es el núcleo a 20: si con una cuota no da entre 90 y 110 %, queda sin conclusión esa cuota a 2.400, y se sigue con las demás.

| | Programa | Núcleo |
|---|---|---|
| Tiene que dar que sí | Sin parar a 100 y sin cuota: 90 % o más, y el reparto bien | A 20, con 0,25 y con 1,00, a 2.400: entre 90 y 110 % |
| Tiene que dar que no | El mismo perfil contra un reparto falso, y los 18 perfiles de la 004, que se sabe que están incompletos | A 100, con 0,25, a 2.400: menos de 90 %, como en la 004 |
| Además | Que el programa llene las dos cuotas | |

### El perfil con perf

**En pausa: está programado y no se midió.** Los criterios se escribieron el 1/1/2027, antes de correrlo con el núcleo.

[perf](https://man7.org/linux/man-pages/man1/perf-record.1.html) es el perfil del propio Linux. Anota cada 4,7 ms de CPU en qué función está el proceso y quién la llamó, y no depende del tic.
No son 5 justos porque la cuota se repone cada 100 ms y el tic es cada 10: podría mirar siempre los mismos momentos, como el perfil de Go. Por ahora tiene una sola corrida
buena: 40 s del programa chico, de a ratos, con 0,25. Registró el 97,1 % y repartió bien, a 5 ms. No se probó con el núcleo ni guardando quién llama a quién, y los grupos (HTTP, NATS, planificador) salen de eso.

#### La prueba corta, unos 23 minutos

Con contenedores reales y las mismas reglas que la medición.

| Qué se corre | Qué tiene que dar | Si no |
|---|---|---|
| **El programa chico, 5 de 60 s:** por fases sin cuota, con 0,25 y con 0,50; de a ratos sin cuota y con 0,25. perf y el perfil de Go a 20 miran **la misma corrida** | perf: entre 90 y 110 % de la CPU, el reparto con 5 puntos de error o menos y la cuota llena | No se mide nada |
| Control que tiene que dar que no | El perfil de Go falla en por lo menos una de las dos "por fases" con cuota, como el 1/1 | No se mide: la prueba ya no muestra el problema que perf tiene que resolver |
| Control que tiene que dar que no | perf contra un reparto falso | No se mide |
| **El núcleo con 1,00:** a 2.400, dos con perf y dos sin, intercaladas; a 600, una con perf. 110 s cada una | perf: entre 90 y 110 %, y hasta un 5 % sin clasificar | Queda sin conclusión esa carga. Si pasa con las dos, no se mide nada |
| Control que tiene que dar que no | Las mismas muestras del núcleo sin quién llamó a quién: más del 5 % sin clasificar | No se mide: la regla no distingue una pila completa de una cortada |
| Cuánto lo altera | El p95 y la CPU, con y sin perf, cambian 10 % o menos | No se mide. Son 2 contra 2, por eso el doble que en la larga |

El control de las pilas muestra que la regla sabe decir que no. No prueba que las pilas estén bien leídas: para eso queda guardado un pedazo de lo que escribió perf, sin tocar.

"De a ratos" con 0,50 no va, porque el 1/1 no llenó la cuota y no se pudo concluir nada.

**Sin clasificar** es lo que no se sabe de quién es: una muestra sin el nombre de ninguna función, o con la pila cortada antes de llegar a algo que diga a qué grupo va. Se admite un **5 %** entre las dos, y cada una se informa
por separado. Una pila cortada que igual dice de quién es cuenta en su grupo, y se informa cuántas son.

#### La medición

Corridas de 180 s, con perf 90 s desde el segundo 60. perf anota unas 210 muestras por cada segundo de CPU, diez veces más que el perfil a 20. En 90 s son unas 4.500 con 1,00 a 600, contra 1.070 en 210 s.

| Orden | Cuota y carga | Corridas | Tiempo |
|---|---|---|---|
| 1 | 1,00 a 2.400 | 3 con perf y 3 sin | 23 min |
| 2 | 1,00 a 600 | 3 y 3 | 23 min |
| 3 | 0,50 a 2.400 | 3 y 3 | 23 min |
| 4 | 0,25 a 2.400 | 3 con | 12 min |
| 5 | 0,25 a 1.600 | 3 con | 12 min |
| 6 | 0,50 a 1.600 | 3 con | 12 min |

Por defecto van las tres primeras, unos 70 minutos. Las otras tres, con `--todas`: suman 35 minutos y solo repiten, con menos CPU, lo que dicen las de arriba.

| Resultado | Qué se concluye |
|---|---|
| Una corrida fuera del 90 a 110 %, con más del 5 % sin clasificar, o que no vale dos veces seguidas | Esa cuota y carga queda sin conclusión. Las demás siguen |
| Un grupo es el mayor en las 3 corridas, y le saca al segundo más que los dos errores **más lo que quedó sin clasificar** | Es en lo que más gasta, para esa cuota y carga |
| Cualquier otra cosa | No se distingue. Se informa cada grupo con su error |
| perf cambia el p95 o la CPU más del 5 % | El reparto vale para el núcleo con perf encima, y se dice al lado |

Lo sin clasificar se suma porque en el peor caso es todo del segundo grupo.

**No es igual al reparto de la 004.** Cuando una goroutine espera, Go elige cuál sigue, y perf sigue viendo a la que esperaba. Ese trabajo se cuenta en el planificador y no en HTTP ni en NATS. Los dos repartos no se comparan.

```powershell
python ensayos/capacidad/perfil_perf.py --corta
```

```powershell
python ensayos/capacidad/perfil_perf.py
```

#### Qué cambió en el código del núcleo para perfilar a 20

Una variable nueva, `PPROF_POR_SEGUNDO`. Vacía por defecto, y solo se lee si el perfil está prendido. Cómo se sabe que no cambia lo ya medido:

- **Sin perfil:** el código que corre es el mismo. `git diff 8ddc3dd -- cmd/nucleo internal` muestra solo `perfil.go`, su prueba y el arranque del perfil en `main.go`.
- **Con el perfil a 100:** una prueba lee el período del perfil y comprueba que sigue siendo el de Go, también después de haber hecho uno a 20.
- **En la medición:** las 9 corridas sin perfil se pueden poner al lado de las de la 004. Duran más, así que es una referencia y no una prueba.

```powershell
python ensayos/capacidad/perfil_tic.py
```

### Cuánto cuesta un evento, y si crece con la carga

Sale del cgroup, no del perfil. Solo con la cuota sin llenar, en las 3 corridas sin perfil.

| Cuota y carga | µs de CPU por evento | Núcleos de CPU, promedio |
|---|---|---|
| 1,00 a 600 | 423 a 426 | 0,255 |
| 1,00 a 2.400 | 297 a 299 | 0,715 |

**No se sabe si un evento cuesta menos con más carga.** La diferencia entre esas dos filas no se puede usar, porque en las corridas de 600 el costo cambió casi 3 veces sin que cambiara la carga:

| Las 6 corridas de cada carga, desde el segundo 20 | 600 ev/s | 2.400 ev/s |
|---|---|---|
| µs por evento del núcleo, del tramo más rápido al más lento de 5 s | 297 a 833 | 280 a 351 |
| Los 5 tramos más rápidos de cada corrida, promedio | 307 a 314 | 283 a 285 |
| Si el costo del núcleo, el de NATS y el de la persistencia suben y bajan juntos (1 es siempre) | 1,00 | No |

En los tramos rápidos de 600, un evento cuesta un 10 % más que en los de 2.400, no un 42 %.

**De dónde viene no está probado.** Que los tres servicios se encarezcan a la vez, y en la misma proporción, apunta a la máquina y no a un servicio. El procesador es un i5-1345U, con 2 núcleos rápidos y 8 lentos, y con poca
carga el sistema puede pasar el trabajo a los lentos. No quedó registrado en cuáles corrió. En los tramos caros la frecuencia baja, pero no tanto como para explicar el salto.

**Hay algo que los núcleos lentos solos no explican:** uno de cada tres tramos es caro, cada unos 15 segundos, y cae en los mismos segundos en las 6 corridas (28, 43, 58, 73...). Algo se repite desde que arranca cada
corrida, del ensayo o de la PC. No se encontró qué.

**Lo que se vio después, el 1/1/2027, en los mismos datos.** También pasa a 2.400 y a 2.800: la respuesta del núcleo se hace más lenta durante 3 o 4 s, cada 15 s justos. En la corrida que falló, el freno de NATS cambió de
lugar ese ciclo, así que depende de algo del ensayo y no de un reloj de la PC. Hay otro cada 60 s, que no se movió. Qué los causa sigue sin saberse. Si tuvo que ver con la falla está en la
[005](../005-freno-de-nats/spec.md#el-ciclo-de-15-segundos).

**Corregido el 1/1/2027:** acá decía que por evento gastaba un 30 % menos a 2.400. Además, a 2.400 NATS usó toda su cuota (0,50).

### La corrección

No se corrigió nada. La carga que decide es 2.400 con 1,00, y ahí el perfil está incompleto también a 20 muestras por segundo.

### Las corridas de 0,25 al lado de las de la 003

| ev/s | 003 | 004 |
|---|---|---|
| 1.600 | 2 de 5 min: falló 1 (p95 de 293 ms) y se sostuvo 1 (156 ms) | 3 de 3 min, sostenidas: 147 a 149 ms |
| 2.400 | 1 de 5 min, sostenida: 371 ms | 3 de 3 min, sostenidas: 167 a 171 ms |

**No son una medida de capacidad y no cambian lo confirmado en la 003 con 0,25, que sigue en 1.200 ev/s.** Duran 3 minutos, y la memoria de NATS recién llegaba a 45 o 66 % de su límite; en
la 003, a 73 u 84 %. Tampoco se puede decir que el sistema mejoró: cambiaron la duración, los lugares del generador y desde cuándo se mide la latencia (segundo 60 en vez de 20), y estas
tenían el perfil prendido. En las dos etapas el núcleo usó toda su cuota.

## Pregunta 3. El corte de 10 minutos

A 60 ev/s y con los límites de la tesis. 50.400 eventos por corrida.

| Espera | Corridas | Pérdidas | Duplicados | Entregas repetidas | Al día en | CPU antes | CPU durante | CPU después |
|---|---|---|---|---|---|---|---|---|
| 100 ms | 3 de 3 bien | 0 | 0 | 46.012 a 46.018 | 4,3 a 5,4 s | 0,173 a 0,175 | 0,109 a 0,110 | 0,158 a 0,173 |
| 20 ms | 3 de 3 bien | 0 | 0 | 47.011 a 47.015 | 3,8 a 4,0 s | 0,212 a 0,216 | 0,107 a 0,111 | 0,209 a 0,211 |

CPU en núcleos, de los cuatro servicios. Las entregas repetidas caen sobre el mismo punto de la base: no son duplicados.

- **Si 20 ms aguanta el corte, según la regla:** sí.
- **Cuánto cuesta:** en esta notebook, los cuatro servicios usaron 0,040 núcleos más antes del corte, en las 3 corridas. El tope de la regla es 0,05.
- **Lo que ese número no dice es cuánto trabajo de más hace.** El núcleo hace lo mismo con las dos esperas, y con 20 ms cada evento le costó un 21 % menos:

  | µs por evento del núcleo | Antes del corte | Durante | Después |
  |---|---|---|---|
  | 100 ms | 934 a 954 | 940 a 955 | 864 a 910 |
  | 20 ms | 738 a 743 | 933 a 977 | 722 a 734 |

  Con la base apagada no se escribe y cuestan igual. Cuando vuelve, se separan otra vez. No es azar: con 20 ms todo lo demás sale más barato. Puede ser que escribir más seguido mantenga despierto al procesador, y no está
  probado. En otra máquina, el costo puede ser mayor.
- **En la 003,** con los adaptadores y a la misma carga, sumó 0,048 en promedio. Según qué corrida se compare con cuál, va de 0,043 a 0,056: no alcanza para asegurar que queda debajo del tope. A 600 ev/s sumó 0,134, en una corrida.
- **Propuesta:** la regla escrita antes de medir se cumplió. **No lo recomiendo todavía:** queda muy cerca del tope y depende de la máquina. Sigue en 100 ms.

## Las corridas que no cuentan

Ninguna: no hubo corridas sin validez, con error ni cortadas.

## Qué no se puede concluir

- **Que 2.800 sea el límite, o que 3.200 falle.** No se probó más arriba.
- **Que a 2.400 el sistema sea confiable.** Falló 1 de 3, sin perder eventos y sin causa probada.
- **Que la memoria de NATS sea el próximo límite.** Es la sospechosa, y hay dos corridas en contra.
- **Que la CPU del núcleo sea el límite.** Tener la cuota llena no lo prueba: así sostuvo 2.800.
- **En qué gasta CPU el núcleo,** qué convendría corregir, ni si un evento cuesta menos con más carga.
- **Cuánta CPU sumaría la espera de 20 ms en otra máquina,** ni que quede siempre debajo del tope.
- **Que 20 ms aguante un corte con más carga,** ni con los adaptadores.

Todo es de una sola notebook, con InfluxDB y sin los adaptadores.

## Lo que no se hizo

- Más de 2.800 ev/s. Hace falta un generador en otra máquina.
- El perfil del núcleo con perf: está programado, sin medir y en pausa. Tampoco la corrección del núcleo.
- Probar la causa de la falla de 2.400: con un registro del recolector de NATS, o con más memoria en NATS.
- Lo que la [spec](spec.md#fuera-de-alcance) dejó afuera.

## Cómo rehacer las tablas

No vuelve a medir: lee lo guardado.

```powershell
python ensayos/capacidad/informe_004.py
```
