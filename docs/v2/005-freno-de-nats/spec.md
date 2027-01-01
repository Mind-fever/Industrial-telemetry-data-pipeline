# 005. Por qué se frenó NATS

**En pausa: está programada y no se midió.** El freno fue de unos segundos en una corrida, sin perder eventos, y conocer la causa no cambia el diseño. La prioridad es conectar el pipeline con el agente de IA. Las condiciones se fijan antes de medir y no se cambian al ver los resultados. Sigue a la
[004](../004-limite-cpu-y-corte/resultados.md), donde una de 3 corridas a 2.400 ev/s falló porque NATS dejó de confirmar por unos segundos, y el [método](../metodo.md) de la v2.

## Pregunta

¿El freno de NATS lo causó su recolector de memoria, trabajando contra el límite de memoria?

## Qué se sabe

- **El freno:** en `limite-2400-r1-i1`, entre los segundos 303,7 y 308,7, NATS usó toda su cuota de CPU (0,50), estuvo frenado en los 50 períodos y casi no confirmó nada.
- **Apareció en 1 de 15 corridas** de 2.400 o 2.800 ev/s con 0,50 en el núcleo, contando la 003 y la 004. Seis de esas duran 3 minutos y no llegan a usar mucha memoria.
- **Cuándo puede pasar:** la memoria de NATS recién pasa los 150 MiB entre los segundos 179 y 234. En una corrida de 10 minutos, quedan unos 6 con la memoria alta.
- **En contra de la hipótesis, la memoria:** tres corridas llegaron a unos 180 MiB sin frenarse, una en la 003 y dos en la 004.
- **En contra de la hipótesis, la CPU:** en las 6 corridas de 2.400 con 1,00 en el núcleo, NATS tuvo la cuota llena en todos los tramos, desde los 41 MiB. Las 6 se sostuvieron, sin reintentos y con
  menos de 0,15 s de atraso. **Quedarse sin CPU, solo, no frena a NATS.**
- **NATS usaría 12 hilos de Go, no 2.** Lo dice el único dato guardado ([`varz.json`](../../../cmd/persistencia/testdata/varz.json)), de la misma imagen con la misma cuota. Se compiló con Go 1.25, que no lee la cuota en
  este Docker. En la 003 y la 004 no se registró. Importa porque Go reserva para el recolector el 25 % de sus hilos: serían 3, y la cuota es de medio núcleo.

Con 0,50 en el núcleo, NATS usa unos 0,42 núcleos. Con 1,00 usa los 0,50 enteros para la misma carga. O sea que 0,42 no es un mínimo que haya que cubrir, y perder 0,08 no alcanza para explicar el freno.

## Hipótesis

Cuando la memoria de NATS se acerca a su `GOMEMLIMIT`, el recolector de Go corre una pasada atrás de otra. Con 12 hilos y medio núcleo, ni su reserva ni su tope lo frenan. Se queda con la mayor parte de la cuota y NATS
deja de confirmar.

**Qué tiene que pasar además de llenar la cuota,** y si se puede ver:

| Tiene que pasar | Se ve en |
|---|---|
| Que la CPU se la lleve el recolector, y no el trabajo de NATS | perf: sí |
| Que las pasadas vayan pegadas, porque la memoria viva está cerca del límite | El registro: sí |
| Que las goroutines que atienden publicaciones queden esperando: Go las obliga a ayudar al recolector cuando piden memoria | En parte. perf dice cuánta CPU se fue en esa ayuda, no cuál goroutine esperó |

### La otra explicación: la máquina lenta

En la 004, el mismo trabajo llegó a costar casi 3 veces más CPU dentro de una corrida. Si la máquina se pone lenta justo ahí, NATS no llega con su cuota, y el recolector, que también cuesta más, aparece gastando mucho. **Un
freno así se le cargaría al recolector sin que sea la causa.**

Para separarlo hay un **testigo de velocidad**: un programa aparte que hace siempre la misma cuenta, de 1 ms, cinco veces por segundo, y anota cuánto tardó. Va en todas las corridas. Puede gastar hasta 0,02 núcleos: si gasta
más, la corrida no vale.

| El testigo en el freno, contra los tramos sanos de la misma corrida | Qué se hace |
|---|---|
| Tardó más de 1,25 veces la mediana, **y** más que en el 90 % de los tramos sanos | **"Pudo ser la máquina".** Ese freno no se le carga al recolector, gaste lo que gaste |
| Otra cosa | La máquina no lo explica. Se sigue con el recolector |
| Faltan datos del testigo | No se sabe |

El 1,25 es el de la regla de [velocidad](../metodo.md#comparar-la-cpu-de-dos-corridas). Lo segundo está porque, si la máquina anda así de lenta muchas veces y NATS no se frena, esa lentitud sola no alcanza. Se informa cuántos tramos
sanos fueron igual de lentos.

**Lo que el testigo no ve:** corre en un procesador y NATS en otro. Si se pone lento solo el de NATS, no se entera. No se cambia el plan de energía de la PC.

### El ciclo de 15 segundos

En la 003 y la 004, cada 15 s justos la máquina parece andar más lenta durante 3 a 4 s. Se ve en lo que tarda en responder el núcleo. **Se miró si el freno de la 004 cae ahí:**

- Antes del freno, lo lento caía en los segundos 4 a 7 de cada vuelta. El siguiente tocaba en el 304.
- Los envíos empezaron a bajar en el **302**, dos segundos antes. O sea que **el freno no empezó con el ciclo,** pero siguió mientras pasaba. Pudo agravarlo.
- Después del freno, el ciclo quedó corrido: pasó a los segundos 0 a 3. Lo que lo causa depende del ensayo, no de un reloj de la PC. Qué es, no se sabe.
- Hay otro cada 60 s. El último terminó en el segundo 300, dos antes del freno.

Con un solo freno no se puede decir más: lo lento ocupa casi un tercio del tiempo, y caer cerca por azar es fácil. La 005 anota en qué punto del ciclo empieza cada freno. **Se informa y no decide:** para eso está el testigo.

### Qué es un freno

Un tramo entre dos lecturas del cgroup, de unos 5 s, desde el segundo 20, en el que pasan **las dos cosas**:

1. NATS estuvo frenado en el 90 % o más de sus períodos de CPU.
2. Dejó de confirmar: en algún segundo del tramo había **más de 1 s de envíos sin salir**. Es el límite de atraso de la 004. Cuando NATS no confirma, se ocupan los 256 lugares del generador y los envíos no salen.

Lo segundo se calcula con los envíos por segundo de `generador.jsonl`: los que tendrían que haber salido menos los que salieron, sobre la carga. **No se usa el atraso que anota el generador, porque se anota
al enviar.** En el medio del freno de la 004 no salía nada, y ese atraso dice 0 en los segundos 306 a 309. Lo que faltaba salir ya iba por 6,5 s.

**Si NATS se traba más de 30 s,** el generador deja de enviar y la corrida sigue contando: los segundos sin envíos valen como "no salió nada". Lo mismo si no llega a terminar: al detenerlo escribe lo de cada segundo. Sin
eso, los peores frenos serían los únicos que no cuentan.

Una corrida cuenta una sola vez, aunque tenga varios. Se cuenta el freno y no la falla, porque la pregunta es por el freno. Las fallas se informan aparte, con las reglas de la 004.

| Se informa aparte, no es un freno | |
|---|---|
| **Cuota llena sin efecto** | NATS frenado en el 90 % o más, y los envíos salen |
| **Sin salir y sin cuota llena** | Más de 1 s de envíos sin salir, con NATS frenado en menos del 90 %. Incluye un freno tan corto que se reparte entre dos tramos: uno seguro se ve si dura unos 10 s |

Contra las 72 corridas guardadas que tienen los dos datos, esta definición marca una: la conocida. Cuota llena sin efecto: 7. Sin salir y sin cuota llena: 1, `a1-1600-r1` de la 003, que también falló. El detalle está en el
[método](../metodo.md#las-reglas-nuevas-contra-todo-lo-guardado). Los valores se eligieron mirando esos datos.

### Qué se suma del recolector

La CPU del recolector tiene cuatro partes. Se informan siempre por separado.

| Parte | Qué es | Entra en el 25 % de Go | Entra en la cuenta |
|---|---|---|---|
| Ayuda | Las goroutines de NATS, obligadas a colaborar al pedir memoria | No | Sí |
| Fondo | Los hilos dedicados al recolector | Sí | Sí |
| Ocioso | El recolector usando hilos de Go que no tenían otra cosa que hacer | No | **Sí** |
| Resto | Barrer lo que ya no se usa y devolver memoria al sistema. Cerca del límite, Go lo hace más seguido | No | Sí |

**El ocioso entra porque gasta la misma cuota.** Go cree que esos hilos están libres, pero con una cuota de 0,50 lo que gastan ahora falta en los próximos milisegundos. Go tampoco lo cuenta cuando
limita al recolector.

**La cuenta es CPU de verdad:** las muestras de perf que cayeron en el recolector, sobre todas las de NATS en ese tramo. Con medio núcleo y 210 por segundo son unas 500 por tramo, y un 40 % tiene un error de 4 a 6 puntos.

**El fondo y el ocioso, perf los ve juntos,** porque el compilador de Go los dejó en la misma función. Cuánto es de cada uno sale de la proporción que anota el registro para las pasadas de ese rato. Es menos exacto que lo
demás, y solo decide si se dice "sobre todo el ocioso". El total no depende de eso.

**El total no usa el tiempo que anota el registro de Go.** Lo mide con el reloj: con NATS frenado, o con 12 hilos peleando por medio núcleo, una pasada parece gastar muchas veces lo que gastó.

### Qué confirma y qué descarta

Son dos pruebas distintas y hacen falta las dos.

**1. Qué hacía el recolector durante cada freno.**

Se miran de arriba hacia abajo y vale la primera que se cumpla. Los tramos seguidos de un mismo freno se juntan.

| Lo que muestran perf, el testigo y el registro | Qué dice de ese freno |
|---|---|
| perf registró menos del 80 % o más del 120 % de la CPU de ese freno, o tiene menos de 50 muestras | No se sabe |
| El testigo anduvo lento, o faltan sus datos | Pudo ser la máquina, o no se sabe |
| El recolector se llevó el 25 % o menos, o el límite no estaba actuando | No fue el recolector |
| Se llevó el 40 % o más de la CPU de NATS, **y por lo menos el doble** que en los tramos sanos de esa misma corrida, con el límite actuando | Fue el recolector |
| Lo mismo, pero sin el ocioso queda debajo del 40 % | Fue el recolector, **sobre todo el ocioso**. Se dice así |
| Otra cosa | No se sabe |

- **El límite está actuando** si el objetivo de memoria de la pasada es menor que el doble de la memoria viva que dejó la anterior, que es el objetivo normal de Go. Se admiten 5 MB de diferencia, por el redondeo.
  En un freno con varias pasadas, tiene que pasar en más de la mitad.
- **El 40 %** es una elección: son 0,20 núcleos, casi la mitad de lo que NATS usa en total. Los controles dicen si separa.
- **Los tramos sanos** son los que no tienen freno, con la memoria arriba del 87 % de `GOMEMLIMIT` (150 MiB con 192). Con 384 también desde 150, porque a más no llega. Se compara con ellos porque con 192 MiB el límite puede estar actuando siempre, desde el minuto 4: sin esa comparación, cualquier freno se
  le cargaría al recolector. Se usa la mediana, y hacen falta 3 por lo menos.

**2. Si cambiando solo la memoria cambia la cantidad de frenos.** Es la comparación de más abajo.

## Cómo se ve el recolector

Con dos cosas a la vez, sin cambiar NATS:

- **perf,** desde otro contenedor: en qué función estaba NATS cada 4,7 ms de CPU. Dice quién se llevó la CPU. Si no fue el recolector, dice también qué fue.
- **`GODEBUG=gctrace=1`:** Go escribe una línea por cada pasada, con la memoria viva, su objetivo y cuántos hilos usa ([documentación](https://pkg.go.dev/runtime#hdr-Environment_Variables)). Dice si el límite estaba actuando. Se guarda entero y
  con la hora de cada línea.

**Es el mismo código que el [perfil del núcleo](../004-limite-cpu-y-corte/resultados.md#el-perfil-con-perf).** La prueba corta de la 004 mostró que perf funciona en este Docker y reparte bien, en una corrida. Si sus controles nuevos no
pasan con el programa chico, hay que pensarlo antes de creerle a esta. De NATS también se admite hasta un 5 % sin clasificar.

**Si alteran la medición:** 3 corridas sin perf ni registro, con 192 MiB, al lado de las 3 primeras con las dos cosas y alternando cuál va antes. Con una diferencia de más del 5 % entre promedios en el p95 o en la CPU de NATS,
se informa junto a los resultados. La CPU se compara solo si NATS no llenó su cuota (llena, da siempre lo mismo) y la [velocidad de la máquina](../metodo.md#comparar-la-cpu-de-dos-corridas) fue parecida. Si un freno deja menos de 2 corridas limpias de algún lado, se informa que no se pudo comprobar. La comparación
entre memorias no se rompe: todas las llevan.

## Antes de medir: la prueba corta y los controles

Con contenedores reales y las mismas reglas. Todas a 2.400 ev/s, con perf y con el registro. **Si uno no da lo que tiene que dar, no se mide la noche.** Donde dice "se detiene" es eso: los demás controles
se corren igual, para ver todo de una vez. La excepción es el testigo solo, que va primero.

| Corrida | Qué tiene que dar | Si no |
|---|---|---|
| **El testigo solo.** 45 s, sin el middleware: la máquina quieta, y después con todos los procesadores ocupados | Lento con la carga, y no más de 0,02 núcleos | No se corre nada más: se ahorra media hora |
| **Freno provocado por CPU.** 6 min y medio con 192 MiB. A los 5 y medio, con el límite de memoria ya actuando, se baja la CPU de NATS a 0,10 por 12 s, con `docker update`, y se repone. Con menos no quedan muestras de perf para decidir | Un freno, y que **no** fue el recolector | La regla no ve un freno, o culpa al recolector de todo: se detiene |
| **Hilos de NATS.** En todas, se leen de su monitoreo y del registro | El mismo número siempre | Se informa. Cambia la explicación, no la regla |
| **Cuota llena y sana.** 3 min y medio con 1,00 en el núcleo, como en la 004 | Hasta el segundo 170: ningún freno, cuota llena sin efecto, y el recolector con menos del 40 % | La regla del 40 % no separa: se detiene |
| **Máquina lenta a propósito.** En esa misma corrida, del segundo 170 al 190, otro contenedor ocupa todos los procesadores | El testigo la marca lenta. Si NATS se frena, no se le carga al recolector | El testigo no sirve: se detiene |
| **Memoria viva.** 10 min con 384 MiB, sin presión | Ningún freno, el límite sin actuar, y la memoria viva de NATS | Sin memoria viva no hay predicción: se detiene |
| **Recolector provocado.** 3 min con 192 MiB y `GOMEMLIMIT` en la mitad de la memoria viva que NATS tenía a los 2 minutos de la anterior | El recolector en el 40 % o más, con el límite actuando | perf o el registro no ven lo que se busca: se detiene |
| **Comparación de eventos.** Con los datos de la primera, se pide un evento de más que nunca se envió | Que falte uno | No se puede decir que no hubo pérdidas: se detiene |

**El control de la máquina lenta es más fácil que el caso real:** ahí se ocupan todos los procesadores, y lo que se sospecha es que el trabajo pase a los núcleos lentos. Que lo vea no asegura que vea lo otro.

**El del recolector provocado puede contestar la pregunta sin gastar la noche.** Si el recolector corre sin parar y NATS sigue confirmando, el mecanismo de la hipótesis no alcanza. Ahí se informa en letras grandes y se decide si
se mide igual. Los controles pueden haber pasado y la noche no valer la pena.

### Qué memoria tendría que provocar el freno

Se dice antes, con la corrida de la memoria viva, y queda guardado con su hora antes de probar ninguna. De ahí salen la memoria viva más alta desde el minuto 4, cuánta memoria pide NATS por segundo, cuánta CPU cuesta una
pasada (según perf) y cuánta memoria usa fuera de la que maneja el recolector.

- **Lugar para trabajar:** `GOMEMLIMIT`, menos lo que usa fuera del recolector, menos la memoria viva.
- **Pasadas por segundo:** lo que pide por segundo, dividido el lugar.
- **CPU del recolector:** las pasadas por segundo por lo que cuesta cada una.

**La predicción:** se frenan los límites en los que esa CPU llega a 0,20 núcleos, o en los que no queda lugar. Se hace para los cinco `GOMEMLIMIT`: 345, 172, 144, 129 y 115 MiB. Después se compara con lo que pasa:

| | Qué dice |
|---|---|
| La primera que se frena es la que se predijo | A favor del mecanismo |
| Se frena otra, o ninguna | El mecanismo no es ese, o la cuenta es mala. Se informa. Pesa en contra, no descarta |
| La predicción también marca 345 | La cuenta es mala o no hay una memoria sana. Se informa y no detiene: eso lo dice la comparación |

Es una cuenta aproximada: supone que lo que NATS pide no cambia con la memoria. Va en la conclusión como apoyo y no cambia el resultado de la tabla final.

## La comparación

Cambia la memoria de NATS. Lo demás es igual a la 004: 2.400 ev/s, 10 minutos, 0,50 en el núcleo, 256 lugares y los mismos límites.

| Memoria de NATS | `GOMEMLIMIT` | Para qué |
|---|---|---|
| Baja: 192 MiB | 144, 129 o 115 MiB | Provocar el freno más seguido |
| 192 MiB | 172 MiB | La de la 004: ver si vuelve a pasar |
| 384 MiB | 345 MiB | Sacar la presión de memoria. Es la regla de la 004, duplicar |

**En la baja se baja solo `GOMEMLIMIT`,** no la memoria del contenedor. El recolector mira ese número. Con un contenedor más chico, Linux también podría frenar a NATS buscando memoria, y no se sabría cuál de los dos fue. En la de
384 cambian las dos cosas, pero el límite del contenedor no actúa en ninguna: su contador de choques dio 0 en todas las corridas guardadas, y se mira en cada una.

**Cómo se elige la baja.** Una corrida con 144, después 129 y después 115. Queda la primera que se frene. Esas corridas no cuentan para el resultado, y una que no vale se repite una vez. Si ninguna se frena, no hay memoria baja y se comparan solo 192 y 384,
en la misma cantidad de bloques.

## Cuántas corridas

Con 3 y 3 no se demuestra nada: si se repitiera el 1 de 3 contra 0 de 3, pasaría por azar la mitad de las veces (p de 0,50, prueba exacta de Fisher).

**Son 22 bloques con las tres memorias, rotando el orden: 66 corridas, 11 por noche.** El número queda fijo ahora.

| Noche | Qué | Tiempo |
|---|---|---|
| Antes | Prueba corta y controles | 29 min |
| Primera | Elegir la memoria baja, hasta 3 corridas | 35 min |
| | Sin perf ni registro, 3 corridas | 35 min |
| | Bloques 1 a 11 | 6 h 23 min |
| Segunda | Los controles de freno por CPU y de cuota llena | 13 min |
| | Bloques 12 a 22 | 6 h 23 min |

La primera son unas 7 horas 35, con 25 minutos de margen, y la segunda, 6 horas 40. Cada corrida de 10 minutos ocupa unos 11,6: los 11,1 de la 004 más lo que tarda perf en escribir, que es una estimación. Si en la primera
entran 10 bloques, el que falta pasa a la segunda.

**Qué diferencia alcanza.** Con 22 y 22, si con 384 no hay ningún freno, hacen falta **5** del otro lado (p de 0,024; con 4 da 0,054). Si hay uno, hacen falta 6, y si hay dos, 8.

**Qué chance hay de verlo,** según cada cuánto se frene de verdad con esa memoria, y si con 384 no se frena nunca. No se sabe cada cuánto pasa: de 1 de 3, lo único que se puede decir es que está entre el 1 y el 91 %.

| Si se frena en | Ver al menos uno, 11 / 22 | Demostrar la diferencia, 11 / 22 |
|---|---|---|
| 1 de cada 10 corridas | 69 / 90 % | 2 / 6 % |
| 1 de cada 6 | 87 / 98 % | 10 / 30 % |
| 1 de cada 3 | 99 / 100 % | 53 / **90 %** |
| 8 de cada 10 (lo que se busca con la memoria baja) | 100 / 100 % | 100 / 100 % |

**Dos noches alcanzan si con 192 se frena 1 de cada 3 veces. Si se frena menos seguido, lo más probable es no poder demostrarlo** con 192. En las 7 corridas de 10 o 15 minutos de la 003 y la 004 pasó una vez. **Lo más probable es terminar sabiendo si la falta de
memoria puede frenar a NATS, y no si fue eso con 192.** La memoria baja está para no quedarse sin nada.

### Entre las dos noches

**No se mira la comparación.** El programa dice solo cuántas corridas son válidas y cuántas no, y el motivo de las que no. No muestra frenos, fallas, atrasos ni el uso del recolector: quedan guardados sin imprimirse. No se
cambia nada entre las dos.

### Si la segunda noche no se completa

| Bloques completos | Qué se hace |
|---|---|
| 22 | Lo planeado |
| De 12 a 21 | Se usan todos los completos, con la misma prueba y la cantidad real. Hasta 15 hacen falta 4 frenos contra 0; desde 16, 5 |
| 11, porque la segunda noche no se hizo | Se concluye con 11 y 11, con 4 frenos contra 0. La chance con 1 de cada 3 es del 53 %, y se dice |
| Menos de 11 | No se compara. Se informan los frenos que hubo y qué mostró perf |

Se puede usar lo que haya porque se cortó por tiempo y nadie vio el resultado. El 4/1 no se mide. Lo que falte no se completa después para llegar a una diferencia.

### Las otras opciones

| Opción | Qué se gana | Qué se pierde |
|---|---|---|
| **Una sola noche, 11 bloques** | El 3/1 queda libre | La mitad de las veces no se demuestra, aunque se frene 1 de cada 3 |
| **Corridas de 30 minutos** | Un 50 % más de tiempo con la memoria alta por hora de medición | Entran muchas menos. Ya no son iguales a la 004, y la base crece tres veces más, así que pueden fallar por otra cosa |
| **Solo 192 contra 384, 33 bloques** | Más chance con la memoria de la 004 | Si con 192 casi no se frena, dos noches sin ningún dato del mecanismo |

## Qué se concluye

"Hay diferencia" quiere decir p menor que 0,05 en la prueba de Fisher, de un solo lado, porque la hipótesis dice para qué lado. Se miran de arriba hacia abajo y vale la primera que se cumpla.

| Resultado | Conclusión |
|---|---|
| Algún freno con 192 no fue el recolector | **Descartada como única causa.** Se informa qué mostró perf |
| Con 384 hay tantos frenos como con 192, o más, y son por lo menos 5 (4 con 15 bloques o menos) | **No se sostiene:** más memoria no lo evita |
| Frenos con 192, todos del recolector, y hay diferencia entre 192 y 384 | **Confirmada** |
| Lo mismo, pero la diferencia está solo entre la memoria baja y 384 | **Muy apoyada, sin demostrar con 192.** Se dice así |
| Frenos solo con la memoria baja, del recolector, y hay diferencia con 384 | **La falta de memoria puede frenar a NATS.** No se sabe si fue lo que pasó en la 004 |
| Cualquier otra cosa, también un freno con 192 y uno con 384 | **No se concluye.** Se informan los datos |

Un freno con 384 se informa siempre con lo que mostró perf: ahí el límite no actúa, así que sería otra causa.

**Si con 192 el freno no vuelve a aparecer:** no se descarta la hipótesis ni se da por arreglado. Con 0 de 22, lo que se puede decir es que, con 95 % de confianza, pasa en menos del 13 % de las corridas
de 10 minutos. La falla de la 004 queda sin explicar y el README sigue como está. Si tampoco aparece con la memoria baja, es un dato en contra de la hipótesis.

**Aunque se confirme,** es para 2.400 ev/s en esta notebook. No se cambia el límite de NATS: solo se propone. No se dice que con más memoria suba la capacidad.

### Qué puede seguir sin respuesta aunque todo salga bien

- **Qué frenó a NATS en la 004.** Esa corrida no tiene perf ni registro, y no se puede recuperar. Lo más que se puede decir es que pasa lo mismo en las mismas condiciones.
- **Si pasa también con 192 MiB,** si se frena menos de 1 de cada 3 veces.
- **Cuál parte de NATS quedó esperando.** perf dice cuánta CPU se llevó el recolector, no a quién se la sacó.
- **Si la máquina se puso lenta solo donde corría NATS.** El testigo corre en otro procesador.
- **Si es otra causa, cuál.** perf muestra en qué estaba NATS. Es una pista, no una prueba.

## Reglas

- **Qué corridas no cuentan:** las que no valen según la 004 y las que no tienen completos perf, el registro, el testigo o el envío por segundo. Se informan, no se repiten y sacan de la comparación a su bloque entero.
  La única que se repite es la que falló antes de empezar a enviar, porque no hay nada que se haya podido ver.
- **Si algo está roto:** con dos errores seguidos la noche se detiene, y el mismo comando sigue desde ahí. Si no, gastaría todas las corridas sin medir ninguna.
- **Los controles de la segunda noche** se repiten una vez si la corrida no valió. Si valió y el control dio mal, no se mide.
- **Picos de la notebook** (más del 85 % de CPU, a 10 s o menos de un freno): la corrida cuenta y queda marcada. Sacarla solo cuando se frena borraría frenos y nunca corridas sanas. La conclusión se calcula con esos frenos y
  sin ellos: si cambia, no se concluye.
- **perf completo:** la misma regla de la 004, entre el 90 y el 110 % de la CPU que contó el cgroup.
- **Sin memoria:** si NATS muere por falta de memoria, se informa aparte. No es un freno. Con dos muertes, la memoria baja se abandona y se sigue con las otras dos. Desde ahí, un bloque cuenta con 192 y 384, y la baja se compara con las que tenga.
- **Las pérdidas de eventos** se miran en todas las corridas, como en la 004. Si aparece una, se informa primero.
- **Cuándo:** la noche del 1 al 2 y la del 2 al 3/1. La cola no empieza un bloque que no termine dentro de las 8 horas de esa noche o antes del 4/1 a las 0:00. **Si no está programada y probada para la primera,** la del 2 al 3 es
  la única y vale la fila de 11 bloques.
- **No corre a la vez** que el perfil del núcleo. Las dos pruebas cortas van una después de la otra, con un solo comando. Esa noche se usa la 005 si pasan sus controles, y si no, el perfil del núcleo.
- **Resultados** en `ensayos/capacidad/resultados-005/`. Los anteriores no se tocan.

## Qué se programó

Se reusaron la cola, `ensayo.py` y las reglas de la 004. Lo nuevo:

1. Una línea en `docker-compose.reparto.yml`, para pasarle `GODEBUG` a NATS. Vacía por defecto.
2. Guardar el registro de NATS entero y con la hora, en lugar de las últimas 400 líneas, sus hilos de Go, y perf durante toda la corrida.
3. En el generador, que al detenerlo escriba lo de cada segundo. No cambia nada de lo que envía.
4. El testigo de velocidad, en `cmd/testigo-velocidad`, y las reglas nuevas: qué es un freno, leer el registro, perf y el testigo, la predicción y la tabla de conclusiones.
5. El orden de las corridas, sobre la cola que ya existe, sin imprimir nada de la comparación hasta el final.
6. La prueba corta con sus controles, que detiene todo si uno no da lo esperado.
7. Las pruebas de todo eso, con la salida del registro y los frenos inventados, y la regla del freno contra las corridas guardadas.

No cambia el código del núcleo, de la persistencia ni de NATS.

```powershell
python ensayos/capacidad/cortas.py
```

```powershell
python ensayos/capacidad/freno.py --noche 1
```

## Fuera de alcance

Cambiar la CPU de NATS salvo en el control, otras cargas, otra versión de NATS, la ventana de duplicados, y buscar otra causa si esta se descarta. Lo que aparezca se anota acá para después.
