# 003. Capacidad máxima y latencia

Aprobada por Santiago el 30/12/2026. Las condiciones se fijan antes de medir y no se cambian después de ver los resultados.
Lo que se sumó después de la primera noche de ensayos está aparte, con fecha, en [Agregado del 31/12/2026](#agregado-del-31122026-después-de-la-primera-noche).

## Por qué

La tesis midió 60 eventos por segundo, la carga nominal, y dice que no buscó la máxima (informe, capítulo 10). La latencia fue de
65 a 70 ms de media, con un p95 por ventana de 10 s de unos 111 a 115 ms (mediana, A13). Faltan dos respuestas:

1. ¿Cuántos eventos por segundo aguanta, qué se agota primero y cuánto sube si se reparten mejor los mismos recursos?
2. ¿De dónde salen los 65 a 70 ms y cuánto se puede bajar sin perder datos ni capacidad?

Con lecturas cada un segundo, 70 ms no incumplen ningún requisito del proyecto. Se mejora porque el código muestra una espera evitable.

## Qué se sabe y qué se supone

| | Dato | Origen |
|---|---|---|
| Medido | 600 ev/s durante 15 min, sin pérdidas, cargando directo al núcleo | Etapa 2 de v2, InfluxDB, una corrida |
| Medido | A 600 ev/s el núcleo usa 18 a 19 % de un núcleo de CPU; su límite es 25 % | Etapa 2 de v2 |
| Medido | La memoria máxima de NATS pasa de 27 a 29 MiB (60 ev/s) a unos 110 a 120 MiB (600 ev/s); su límite es 192 MiB | A13 y etapa 2 de v2 |
| Hipótesis 1 | Lo primero que se agota es la CPU del núcleo, cerca de 800 ev/s | Proyección lineal |
| Hipótesis 2 | Después sigue la memoria de NATS, cerca de 1.100 ev/s: recuerda los identificadores de los últimos 2 min | Proyección lineal, causa sin probar |
| Hipótesis 3 | Unos 50 ms de la latencia son la espera para juntar un lote: `esperaLote` es 100 ms y a 60 ev/s nunca se llenan los 500 | Lectura de `cmd/persistencia/main.go` |
| Hipótesis 4 | Cada adaptador envía de a una lectura y espera la respuesta: eso limita cada fuente, no el total | Lectura de `internal/envio/envio.go` |

## Parte A. Capacidad

Con InfluxDB, la espera actual de 100 ms y el código de `main` más la medición de tramos de la parte B. En tres pasos:

1. **Límites de la tesis:** cuánto aguanta y qué se agota primero.
2. **Reparto nuevo:** más recursos para lo que se agotó, dentro del mismo presupuesto de 2 GB y 4 núcleos.
3. **Dos copias del núcleo,** solo si el primer límite es su CPU.

La carga entra por HTTP al núcleo, con el generador de la etapa 2.

- **Escalones:** 600, 800, 1.000, 1.200, 1.600, 2.000 y 2.400 ev/s, de 5 min cada uno, con volúmenes nuevos. Se para en el primero que
  falla. Si falla 600, se prueba 300. Si no falla ninguno, se informa "al menos 2.400".
- **Un escalón se sostiene si:** no falta, sobra ni cambia ningún evento; el generador nunca se atrasa más de 1 s; la mediana de la cola
  en el último minuto no supera a la del segundo minuto en más de un segundo de carga; los reintentos no pasan del 0,01 % de los
  eventos, con el motivo de cada uno registrado; y ningún contenedor se queda sin memoria ni se reinicia.
- **Si el generador se atrasa más de 1 s:** tiene 64 lugares para peticiones a la vez. Con los 64 ocupados, el que no responde a tiempo es
  el sistema: el escalón falla. Con lugares libres, el límite es del generador: la corrida no vale y se repite. Para distinguirlo, el
  generador registra el atraso, los lugares ocupados y el tiempo de respuesta. Un núcleo sin CPU se ve así: responde lento, sin
  reintentos y sin cola en NATS, que está después.
- **Confirmación:** el mayor escalón sostenido se repite dos veces, una de 5 min y otra de 15. Son 3 corridas en total: la primera cuenta, y
  con ella se eligió el escalón. Si falla una, se pasa al escalón anterior, con sus propias dos repeticiones.
- **Por qué 15 min:** a 600 ev/s, en la etapa 2, la memoria de NATS subió hasta el minuto 5 o 6 y después osciló; en `timescale-c1-r2` el
  pico fue a los 14 min. Cinco minutos sirven para descartar escalones, no para decir que uno se sostiene.
- **Qué se agotó:** se guarda por contenedor la CPU, el tiempo frenado por su límite (`cpu.stat`) y la memoria. La causa solo se afirma si el
  paso 2 la prueba.
- **Límite de la notebook:** en cada corrida se registran la CPU total y la frecuencia del procesador. Si un escalón falla con la CPU total
  arriba del 85 %, el límite puede ser de la notebook: se informa así, no se le atribuye al middleware y no se hace el paso 2 sobre esa falla.
  Cambio del 31/12/2026, antes de medir: la frecuencia queda como dato informado y no decide. En la prueba corta, con 600 eventos por segundo
  constantes, su mediana por minuto fue 189, 196 y 213 % de la nominal: varió un 13 % sin que cambiara la carga.
- **Cómo se informa:** "sostuvo X durante 15 minutos", y qué escalón falló. No se dice "la capacidad máxima es X": entre dos escalones no se
  sabe dónde está el límite, y más allá de 15 min no se midió.

### Paso 2. Reparto nuevo

El presupuesto de la tesis reparte 4 núcleos y 2 GB: middleware 2 núcleos y 672 MiB, Grafana 1 y 512 MiB, sistema operativo y Docker 1 y
512 MiB. Grafana sale del equipo de borde: en una planta puede correr en otra máquina y consultar la base. La reserva del sistema no se toca.

- **Tope del middleware:** 3 núcleos y 1.184 MiB.
- **El cambio:** se duplica el límite que se agotó, y solo ese (por ejemplo, el núcleo de 0,25 a 0,50). Si es memoria, también `GOMEMLIMIT`.
  Es un solo cambio, fijado antes de medir. Lo que sobra queda sin asignar.
- **Se mide** desde el escalón que falló hacia arriba, y se confirma igual que en el paso 1.
- **Resultado:** si el escalón que fallaba ahora se sostiene, la causa del primer límite queda probada. Se informa cuánto subió y qué parece
  agotarse después. Si no se sostiene, el primer límite se informa como no identificado.

### Paso 3. Dos copias del núcleo

Compara dos copias de 0,25 con una de 0,50: la misma CPU en total. No busca más capacidad, sino comprobar que el trabajo se puede repartir.

- **Se mide** el escalón confirmado en el paso 2. Si no se sostiene, se baja de a un escalón. Se confirma igual que en el paso 1.
- **Vale si** cada copia recibió entre el 40 y el 60 % de las lecturas, según sus propios contadores.
- **Queda probado que se reparte si** sostiene el mismo escalón o el anterior. No prueba que funcione en varias máquinas.

## Parte B. Latencia

- **Por tramo:** de la lectura a la cola (hora de guardado en NATS), de la cola al cierre del lote, y del cierre a la respuesta 204 de la
  base. El segundo contiene la espera del lote y es el que prueba o descarta la hipótesis 3.
- **Percentiles de toda la corrida:** hoy se guardan cada 10 s y no se pueden combinar. La persistencia suma un histograma acumulado,
  por tramo y total, con pasos de 1 ms y memoria fija.
- **Corridas:** 2 min 20 s cada una. Se descartan los primeros 20 s y se mide sobre los 2 min restantes.
- **Candidatos:** `esperaLote` de 100, 50, 20 y 10 ms, a 60 ev/s con los dos adaptadores y a 600 ev/s con el generador. Una corrida de cada uno.
- **Control:** la de 100 ms a 60 ev/s tiene que dar una media de 60 a 75 ms, como en A13; si no, se busca la diferencia antes de seguir.
- **Objetivo de mejora:** p95 de toda la corrida menor a 50 ms en las dos cargas y, a 60 ev/s, en cada fuente. No es un requisito del proyecto.
- **Regla de elección:** el valor más alto que llega al objetivo, sin pérdidas y dentro del tope de CPU de abajo. Si ninguno llega, queda
  100 ms, se informa y no se cambia el objetivo.
- **Confirmación:** 3 corridas en total de 100 ms y 3 del elegido, en cada carga. La primera es la de los candidatos: cuenta, y con ella se
  eligió el valor. Las dos restantes se intercalan (100, elegido, 100, elegido). Se informan las tres por separado, y el elegido tiene que
  llegar al objetivo en las tres; si no, queda 100 ms.
- **Después, con el elegido y los límites de la tesis:** una corrida de 5 min del escalón confirmado en el paso 1 y un corte de la base de
  10 min. No puede perder datos ni capacidad.

### Qué se paga por esperar menos

No hay un valor bueno para todos: esperar junta lotes grandes y cuida la base; esperar menos baja la latencia y escribe más seguido.

| Costo posible | Qué se mide | Tope |
|---|---|---|
| Más escrituras y lotes más chicos | Escrituras por segundo y eventos por lote | Se informa |
| Más CPU en persistencia, NATS e InfluxDB | CPU de los seis servicios, a cada carga | Hasta 0,05 núcleos más que con 100 ms |
| Más escritura en disco, que desgasta la memoria de un equipo de borde | Bytes que InfluxDB y NATS mandaron al disco (`/proc/1/io` de cada uno) | Se informa, con lo que se pueda medir |
| Menos capacidad | El escalón confirmado en el paso 1 | Lo tiene que sostener |
| Recuperación más lenta después de un corte | Tiempo hasta ponerse al día, un corte con el elegido | Se informa |

Durante la recuperación la cola está llena y los lotes salen completos sin esperar, así que ahí no debería cambiar. El corte comprueba que no
se pierden datos; no permite comparar la recuperación con la de 100 ms, porque no se repite con ese valor.
`blkio` no sirvió: en esta PC no trae contadores (prueba corta, 30/12/2026).

- **Es configurable:** cada instalación puede elegir. Una planta que lee cada un segundo puede preferir 100 ms y cuidar el disco.
- **Alternativa, solo si ningún valor fijo sirve en las dos cargas:** escribir apenas llega algo y juntar lo que se acumule mientras
  tanto. Se adapta sola a la carga, pero cambia la lógica de consumo y necesita su propia spec.

## Agregado del 31/12/2026, después de la primera noche

Se escribió después de ver A1 y B1 y antes de medir lo que sigue. Los topes, los objetivos y los resultados de esa noche no cambian.

**Por qué:** con los límites de la tesis se confirmaron 1.200 ev/s y 1.600 falló, con un atraso de 4,3 s. El atraso pasó de 1 s en dos momentos,
y en los dos la CPU de la notebook estaba arriba del 90 %. El primero empezó 4 s después de que el escritorio de Windows se reiniciara; el
segundo no tiene causa identificada. La regla del límite de la notebook usa la mediana de un minuto y no ve picos de segundos.

1. **El confirmado con los límites de la tesis es 1.200, pase lo que pase:** 1.600 ya falló una vez. Repetirlo solo sirve para saber desde qué
   escalón probar la causa. Se informan todas las corridas.
2. **Si 1.600 vuelve a fallar sin picos,** el paso 2 sigue como estaba.
3. **Si 1.600 se sostiene,** se sube a 2.000 y 2.400 con los límites de la tesis, hasta que un escalón falle dos veces. El paso 2 prueba la
   causa en ese escalón. Si ninguno falla dos veces, la causa queda como no identificada: el paso 2 se mide desde 1.600, con la CPU del núcleo
   duplicada, y solo informa cuánto sostiene.
4. **Pico de la notebook:** una muestra de CPU total de más del 85 % (se toma una cada 5 s). Una falla coincide con un pico si su único motivo
   es el atraso y cada vez que pasó de 1 s hubo un pico entre 10 s antes y 10 s después de que empezara. Si queda un atraso sin pico, u otro motivo
   de falla, no coincide. Dos atrasos separados por 10 s o menos son el mismo. La falla que coincide se repite una sola vez, y vale lo que dé la
   repetición. Rige para los pasos 1, 2 y 3.
5. **Si las dos fallas de un escalón del paso 1 coinciden con picos,** cuentan como dos y el paso 2 se mide ahí, pero la causa queda como no
   identificada: no se puede separar el límite del middleware del de la notebook.
6. **Latencia:** la espera por defecto queda en 100 ms. Se suman 2 corridas de 100 ms y 2 de 20 ms, intercaladas, a 60 ev/s con los adaptadores,
   para tener 3 de cada una. 20 ms se informa como opción configurable: cuánto baja la latencia, cuánta CPU cuesta, que supera el tope de 0,05
   núcleos y que no se probó con un corte de la base.

El paso 3 conserva su condición: se hace si el límite identificado es la CPU del núcleo y el paso 2 confirmó un escalón.

**Sin explicar:** a 600 ev/s el núcleo usó entre 0,22 y 0,25 núcleos (prueba corta y primera noche), y en la etapa 2 había usado de 0,18 a 0,19.
La PC estaba enchufada en todas estas corridas. No se investiga más en esta etapa.

## Qué cambia en el código

- `cmd/generador-carga` y los scripts de ensayo, adaptados de la etapa 2. Todo lo propio de una base (levantarla, leer lo guardado) queda
  detrás de la opción `--base`, para usarlos después con TimescaleDB. En esta etapa se prueban solo con InfluxDB.
- `ESPERA_LOTE` como variable de entorno, 100 ms por defecto hasta elegir. Vale solo para la telemetría: las métricas siguen en 100 ms.
- Los tramos y el histograma de latencia, con pruebas.
- Un archivo de Compose aparte con los límites del paso 2 y las dos copias del paso 3, sin el puerto fijo del núcleo. Las métricas de cada
  copia tienen que poder distinguirse; hoy las dos usarían el mismo nombre.

No cambian el modelo de datos, las garantías de entrega ni los límites del `docker-compose.yml` de la tesis.

## Fuera de alcance

Buffer de los adaptadores en disco, MQTT con usuario y TLS, TimescaleDB, la unión con el agente, equipos ARM, Kubernetes, varias
máquinas y copias de la persistencia. La capacidad medida es la del
núcleo en adelante, en una notebook con Docker: no incluye los adaptadores ni es la de una planta. Los resultados son con InfluxDB: la
espera elegida no se traslada a TimescaleDB sin medirla.

El presupuesto de 2 GB y 4 núcleos es una restricción elegida para la tesis, simulada en una PC x86: no dice cuánto aguanta una Raspberry. En
una planta, la mensajería y la base suelen ir en una PC industrial. Separar el equipo junto a las máquinas de la PC de planta es otra spec.

### Para después del 5/1

- Medir un perfil "servidor": la mensajería y la base en una PC dedicada con más recursos, y Grafana afuera. Se hace una sola vez, con
  TimescaleDB, antes de unir el proyecto con el agente.

Lo que aparezca durante esta etapa se anota acá y no se suma al alcance.

## Entregables para el post del 5/1

Capacidad con los límites de la tesis y con el reparto nuevo, primer límite, resultado de las dos copias, latencia antes y después, una figura y las tablas para el README. `v1-tesis` queda intacto. En el post va
"sostuvo X durante 15 minutos", no "la capacidad máxima es X".

**La fecha manda: se recorta el alcance, no la calidad.** Si falta tiempo, se saca en este orden:

1. El paso 3, las dos copias.
2. El corte de la base: el valor por defecto sigue en 100 ms y el elegido se presenta como opción, sin probar ante un corte.
3. El paso 2: el primer límite se informa como no identificado.

Las 3 corridas de cada resultado no se recortan: un número sin confirmar no va al post.
