# 004. Primer límite, CPU del núcleo y corte con 20 ms

Aprobada por Santiago el 31/12/2026, con dos ajustes en la pregunta 2 que ya están incorporados. Las condiciones se fijan antes de medir y no se cambian después de ver los resultados. Sigue a la
[003](../003-capacidad-y-latencia/resultados.md), que terminó en 2.400 ev/s sin encontrar el límite.

## Preguntas

1. ¿Cuál es el primer escalón que falla dos veces, y por qué?
2. ¿En qué gasta CPU el núcleo?
3. ¿La espera de 20 ms aguanta un corte de la base de 10 minutos sin perder datos?

## Qué se sabe

Todo sale de las corridas guardadas de la 003, sin medir de nuevo.

- **El generador puede ser un límite.** Manda hasta 64 peticiones a la vez. Con 2.400 ev/s, en todos los segundos medidos se llenaron
  los 64 lugares, también en las corridas que se sostuvieron. Por eso "los lugares estaban llenos" no distingue al sistema del generador.
- **El núcleo usa toda su cuota de CPU** a 1.600 y a 2.400 ev/s, con 0,25 y con 0,50. No se sabe en qué, ni cuánto cuesta un evento: con la
  cuota llena, la CPU dividida por los eventos es casi la cuota dividida por la carga.

| CPU que usó el núcleo, de su cuota | 1.600 ev/s | 2.400 ev/s |
|---|---|---|
| Cuota de 0,25 | 99,9 % | 99,4 % |
| Cuota de 0,50 | 99,2 % | 98,0 a 98,5 % |

- **La memoria de NATS** llegó a 180 de 192 MiB a 2.400 ev/s, a los 8 minutos. Hipótesis: guarda los identificadores de los últimos 2 minutos,
  que crecen con la carga. No está probado.

## Reglas comunes

- **Dónde:** la misma notebook, enchufada, sin otro uso y sin otros contenedores en marcha. Del núcleo en adelante y con InfluxDB.
- **Una corrida se sostiene** con las reglas de la 003: no falta, sobra ni cambia un evento; atraso de hasta 1 s; la cola no crece más de un
  segundo de carga; reintentos de hasta el 0,01 %; y ningún contenedor sin memoria ni reiniciado.
- **3 corridas** para todo lo que vaya al post o al README. Se informan una por una, con las que fallan.
- **No cambian** las garantías de entrega, el modelo de datos ni los límites del `docker-compose.yml`. La ventana de duplicados de 2 minutos es
  parte de las garantías: no se achica, aunque sea la causa.
- **Resultados** en `ensayos/capacidad/resultados-004/`. Los de la 003 no se tocan.
- **Una corrida no vale** si falta una observación o si el límite fue del generador. Se conserva, se informa y se repite una vez.

## Pregunta 1. El primer límite

### Primero, el generador y la notebook

El generador pasa de 64 a **256 lugares**. Con 256, a 4.800 ev/s, alcanza para respuestas de hasta 53 ms en promedio.
Se prueba contra un receptor que solo contesta 204, sin el middleware, a **6.000 ev/s** (25 % más que la carga máxima), 2 minutos cada vez:

1. con respuesta inmediata;
2. con 30 ms de demora.

**Pasa si,** en las dos, el atraso es de hasta 100 ms, no hay reintentos y la CPU de la notebook queda en 50 % o menos en cada minuto (mediana).
Si no pasa, se prueba 4.800 y después 3.600, y la carga máxima del ensayo es la que pasó dividida por 1,25. Si no pasa 3.600, la pregunta 1 no se hace.

**Cambio del 31/12/2026, hecho después de ver esta comprobación y antes de medir la pregunta 1.**

- **Qué dio con la regla anterior:** no pasó con 6.000 (atraso de 111 ms sin demora y de 117 ms con 30 ms) ni con 4.800 (163 ms con 30 ms). Pasó con 3.600: carga
  máxima de 2.880 ev/s, o sea que la pregunta 1 terminaba en el escalón de 2.800.
- **Por qué se cambia:** en esas tres corridas, el atraso de más de 100 ms está en un solo segundo del arranque (el 2, el 0 y el 0). Desde el segundo 20 no pasa de 17 ms.
  Las corridas de la pregunta 1 no usan los primeros 20 s para la latencia ni la CPU, y en ellas se admite hasta 1 s de atraso. La regla anterior ponía el tope por el
  arranque, no por lo que el generador puede mantener.
- **Regla nueva:** hasta 100 ms desde el segundo 20 y hasta 1 s en los primeros 20 s. Lo demás no cambia y se exige en toda la corrida: ni reintentos ni rechazadas, todo
  lo previsto enviado y la CPU de la notebook. Si falta el registro por segundo o no están todos los segundos, no pasa.
- **Lo que hay que saber al leerla:** se eligió conociendo los datos, y con ella esas seis corridas habrían pasado, también las de 6.000. Por eso no se reutilizan: el
  generador se mide de nuevo. Las anteriores quedan en `ensayos/capacidad/resultados-004/generador-regla-anterior/`.

### Con qué límites y hasta dónde

- **Límites:** los que sostuvieron 2.400 en la 003. Núcleo con 0,50; el resto, los de la tesis (NATS 0,5 y 192 MiB, InfluxDB 0,5 y 352 MiB,
  persistencia 0,25 y 32 MiB). Son los únicos con una carga alta confirmada. Con 0,25 en el núcleo no se busca.
- **Escalones:** 2.400, 2.800, 3.200, 4.000 y 4.800 ev/s. 2.400 se repite como control, porque cambia el generador.
- **Tope:** 4.800, 80 veces la carga nominal. Si ninguno falla dos veces, se informa "no falló hasta 4.800" y la causa queda sin identificar.
- **10 minutos por corrida.** En la 003 la memoria de NATS llegó al máximo a los 8 minutos: con 5 no alcanza.

### Cómo se decide

1. Se sube mientras el escalón se sostenga. Si falla, se repite hasta tener dos fallas o dos corridas sostenidas.
2. **Dos fallas:** es el escalón buscado. Se hace una tercera corrida, para informar "falló 2 de 3" o "3 de 3".
3. **Una falla y dos sostenidas:** el escalón queda como inestable, se informa y se sigue subiendo.
4. **El escalón anterior** se completa a 3 corridas, dos de 10 minutos y una de 15. Si falla dos veces, el escalón buscado pasa a ser ese. Si falla una,
   es inestable. En los dos casos se baja uno. Se informa como capacidad solo uno con 3 de 3.
5. **Falla con pico de la notebook** (misma definición de la 003): se informa, no cuenta y se repite, hasta dos veces por escalón. Si la tercera también
   tiene un pico, o la CPU de la notebook pasa del 85 % en la mediana de un minuto, el límite es de la notebook y la búsqueda termina ahí.
6. **Atraso:** antes se decidía por los lugares llenos. Ahora la comprobación previa muestra hasta qué carga y demora responde el generador.
   Si el atraso pasa de 1 s sin llegar a los 256 lugares, la corrida no vale.

### Por qué falla

La causa se prueba, no se deduce de los contadores.

- **Sospechosos,** en este orden: (a) la memoria de un servicio que llegó al 85 % de su límite o se quedó sin memoria; (b) la CPU de un servicio
  que usó el 95 % de su cuota. Si hay varios de CPU, primero el del tramo donde creció la demora: hasta la cola, el núcleo y después NATS; desde la cola,
  la persistencia y después InfluxDB. El tiempo frenado se informa y no decide.
- **Prueba:** se duplica solo el límite del primer sospechoso, y se repite el escalón que falló: 2 corridas de 10 minutos y una de 15.
- **Causa probada:** 3 de 3 sostenidas. Con menos, se vuelve atrás y se prueba el segundo sospechoso, solo. No hay un tercero.
- **Si ninguno alcanza,** la causa se informa como no identificada. Puede ser la suma de dos límites, y eso no se prueba.
- **Presupuesto:** cada cambio entra en el tope de la 003 para el middleware, 3 núcleos y 1.184 MiB.

## Pregunta 2. La CPU del núcleo

### pprof

- **Apagado por defecto.** Se prende con `PPROF_ESCUCHA`. Solo acepta una dirección de `127.0.0.1`; con otra, el núcleo no arranca.
- **Sin puerto publicado.** El perfil se lee desde un contenedor auxiliar que comparte la red del núcleo, así su CPU no se le carga al núcleo.

### Qué se mide

Corridas de 3 minutos, con el generador de 256 lugares. El perfil toma 90 segundos, del 60 al 150. La latencia y la CPU se miden desde el segundo 60.

| Cuota del núcleo | Carga | Con perfil | Sin perfil |
|---|---|---|---|
| 0,25 | 1.600 y 2.400 | 3 de cada una | |
| 0,50 | 1.600 | 3 | |
| 0,50 | 2.400 | 3 | 3 |
| 1,00 | 600 | 3 | 3 |
| 1,00 | 2.400 | 3 | 3 |

**1,00** está para ver cuánta CPU pide el núcleo si la cuota no lo frena. No es un reparto propuesto. Go usa 2 hilos de ejecución con las tres cuotas,
así que ese ajuste no cambia.

**Cuota llena:** el núcleo usó el 95 % o más de su cuota. Es una regla para interpretar la CPU, no una prueba de que ese sea el límite de capacidad.

### Primero, si se repite lo de la 003

La 003 usó 64 lugares. Antes de explicarla con el perfil, tiene que repetirse con 256: la cuota llena en las 3 corridas de las cuatro combinaciones, 1.600 y
2.400 con 0,25 y con 0,50. Se mira en los segundos en que no se está tomando el perfil (20 a 60 y 150 a 180), para que no lo cause el perfil.
**Si alguna no se repite,** se informa como hallazgo y el perfil no se usa para explicar la 003.

### Cuánto altera el perfil

Las corridas con y sin perfil se intercalan. Se compara el p95 en las tres combinaciones que tienen las dos, y la CPU solo donde la cuota no esté llena.
Con una diferencia de más del 5 % entre promedios, se informa junto a los resultados del perfil.

### Cómo se concluye

- **Las muestras se reparten en grupos fijados ahora:** recolector de memoria, planificador de Go, HTTP, JSON y transformación, publicación en NATS,
  métricas y log, y otros. Cada muestra va a uno solo, según su pila de llamadas. Las llamadas al sistema van al grupo que las hizo y se informan aparte.
- **El perfil sirve** si suma al menos el 90 % de la CPU que contó el cgroup en la misma ventana. Si no, se informa como incompleto.
- **En qué gasta:** la parte de cada grupo, en cada combinación. Un grupo se nombra como el principal solo si es el mayor en las 3 corridas.
- **Cuánto cuesta un evento:** se concluye solo de combinaciones sin la cuota llena en ninguna de sus corridas.
- **¿Crece con la carga o hay una parte fija?** Se compara la CPU a 600 y a 2.400 ev/s con 1,00, en total y por grupo, en las corridas sin perfil para el total.
  Si crece en proporción, a 2.400 usa 4 veces la de 600. Si usa menos de 3,6 veces, se informa la parte que no creció con la carga. Son dos puntos: muestran cuánto
  creció, no la forma de la curva. Si alguna de las dos llena la cuota, la comparación no se hace.

### Si hay algo corregible

- **La carga que decide** es 2.400 con 1,00 si ahí la cuota no se llenó en ninguna corrida. Si se llenó, 600 con 1,00. Si también se llenó con 600, no se corrige nada y se informa.
- **Se corrige** si un grupo o una función propia usa al menos el 10 % de la CPU en las 3 corridas de esa carga, y el cambio queda dentro del núcleo, sin tocar
  las garantías, el modelo de datos ni la interfaz HTTP.
- **De a un cambio, y dos como máximo.** Lo demás va a la lista para después.
- **Antes y después:** 3 y 3 corridas intercaladas, sin perfil, en la carga que decide y a 2.400 ev/s con 0,50.
- **Se queda** si en la carga que decide la CPU por evento baja al menos un 10 % en promedio y ninguna corrida de después gasta más que alguna de antes; y si en
  ninguna de las dos hay pérdidas ni el p95 sube más del 5 %. Si no, se revierte y se informa. Si una de esas corridas llena la cuota en la carga que decide, no
  sirve para comparar: el cambio se revierte y se informa.
- **Si alguna corrida falla** (agregado el 31/12/2026, antes de medir):
  - **En la carga que decide,** de antes o de después y por cualquier motivo, también por atraso: no se puede comparar. El cambio se revierte y se informa.
  - **A 2.400 ev/s con 0,50:** si falla alguna de después y ninguna de antes, el cambio se revierte. Si también falla alguna de antes, se informa y esa
    comparación no se usa a favor ni en contra del cambio, salvo por lo que sigue.
  - **Una pérdida de eventos en cualquier corrida de después,** en cualquiera de las dos cargas, revierte el cambio siempre, aunque también haya fallado alguna
    de antes. Pérdida es un evento que falta, sobra o tiene otro valor, o una lectura rechazada.
- **No se dice que suba la capacidad:** la pregunta 1 se mide sin el cambio y no se repite.

## Pregunta 3. El corte de 10 minutos

- **Corridas:** 3 con 100 ms y 3 con 20 ms, intercaladas, a 60 ev/s y con los límites de la tesis. 1 minuto antes, 10 con InfluxDB detenido y 3 después.
- **Por qué 60 ev/s:** es la carga nominal. A 600, los 10 minutos ocupan unos 93 MB y la cola tiene 67 MB (64 MiB): se llenaría por diseño.
- **La carga entra directo al núcleo.** Así se compara evento por evento. La espera es de la persistencia y no cambia los adaptadores.

| Qué | Cómo |
|---|---|
| Pérdidas | Eventos que faltan o tienen otro valor |
| Duplicados | Puntos de más en la base. Las entregas repetidas se informan aparte: caen sobre el mismo punto |
| Tiempo hasta ponerse al día | Desde la orden de arrancar InfluxDB hasta que en la cola queda un segundo de carga o menos. Se mira cada 0,2 s |
| CPU | De los cuatro servicios: antes, durante el corte y después |

- **20 ms aguanta el corte si,** en las 3 corridas, no hay pérdidas ni duplicados y se pone al día en no más de 5 s por encima de la peor de 100 ms.
- **El valor por defecto sigue en 100 ms.** Propongo cambiarlo solo si aguanta el corte y su CPU antes del corte suma hasta 0,05 núcleos. Lo decide
  Santiago, sabiendo que a 600 ev/s ya superó ese tope en la 003.

## Fuera de alcance

Más de 4.800 ev/s, corregir el primer límite, medir la capacidad con el núcleo corregido, dos copias del núcleo, los adaptadores a carga alta, un corte a carga
alta, InfluxDB en pausa en lugar de detenido, TimescaleDB y ARM. Lo que aparezca se anota acá para después.

## Si falta tiempo

El post sale el 5/1 con lo confirmado. Se saca primero la pregunta 3 y después la corrección de la 2. Si nada llega, se publica el borrador actual.
