# 003. Plan

Cómo se hace lo que pide la [spec](spec.md). Rama `v2-capacidad`, desde `main`.

## Decisiones

1. **Una sola versión del código para todos los ensayos.** La medición de tramos entra antes de la parte A. Así, entre una corrida y otra
   cambian solo la carga, los límites o `ESPERA_LOTE`, por configuración.
2. **Histograma acumulado en la persistencia, leído por HTTP.** Uno por fuente y por tramo, con pasos de 1 ms hasta 2 s y un último casillero
   para lo que pase de ahí. Se lee en `GET /latencias`, en el puerto de `/salud`, que se publica solo en el Compose del ensayo. Para descartar los
   primeros 20 s se lee dos veces y se restan. Lo de cada 10 s y los tableros siguen igual.
3. **Tres marcas por evento, además de su hora:** guardado en NATS (viene en el mensaje), cierre del lote y respuesta 204. El total sigue siendo
   el de la tesis: de la hora del dato al 204. Una diferencia negativa se cuenta aparte, no como cero.
4. **`ESPERA_LOTE` va al consumo de telemetría.** El de métricas conserva sus 100 ms.
5. **El generador dice por qué se atrasó.** Por segundo guarda el atraso máximo, los lugares ocupados y el tiempo de respuesta; de cada
   reintento, el motivo. En el primer segundo con más de 1 s de atraso se mira ese y el anterior: si los 64 lugares llegaron a llenarse, falló el
   sistema; si no, la corrida no vale.
6. **Las métricas distinguen copias solo si se pide.** Con `METRICAS_INSTANCIA=si`, el núcleo suma la etiqueta `instancia` con el nombre del
   contenedor. Sin la variable, las métricas son las de la tesis.
7. **Las lecturas se reparten por DNS de Docker,** sin balanceador. La prueba corta comprueba el 40 a 60 %. Si no se cumple, el generador
   reparte sus peticiones por turnos entre las direcciones del núcleo (`REPARTO=turnos`), y se informa así.
   Resultado de la prueba corta, a 600 ev/s: 45/55, 53/47 y 52/48. Se usa DNS.
8. **La base queda detrás de `--base`:** archivos de Compose, servicio y lectura de lo guardado. `timescale` se conserva de la etapa 2, sin
   probar acá, y avisa si falta su archivo de Compose, que está en la otra rama.

## Qué recurso se agotó

Se decide con la corrida que falló, con esta regla fijada antes de medir:

1. Es la memoria si el contenedor se quedó sin memoria (OOM) o si su memoria sin caché (`total_rss` de `memory.stat`) llegó al 85 % del límite.
   El 85 % es porque `GOMEMLIMIT` está en el 90 %: cerca de ahí Go gasta CPU en liberar memoria, y parecería un problema de CPU.
2. Si no, es la CPU del servicio con más períodos frenados por su cuota, sobre sus períodos totales.
3. Si ninguno fue frenado en al menos el 5 % de los períodos, no se identifica y el paso 2 no se hace.

Es una sospecha hasta que el paso 2 la prueba.

`failcnt` se guarda y se informa, pero no decide: en cgroup v1 también sube cuando la caché de archivos llega al límite y el kernel la libera,
sin que falte memoria. NATS e InfluxDB escriben a disco, así que podría dar un falso positivo.

## Cuándo el límite puede ser de la notebook

La PC tiene un i5-1345U (2 núcleos rápidos y 8 de bajo consumo, 12 hilos) y 16 GB; Docker usa 12 hilos y 7,6 GiB. Cada 5 s se guardan la CPU
total y la frecuencia, como porcentaje de la nominal. Antes de aplicar la regla anterior a un escalón que falló, se mira la CPU:

- **CPU total:** la mediana de algún minuto completo de la corrida pasó del 85 %.
- **Frecuencia:** se informa y no decide. En la prueba corta varió un 13 % entre minutos con la misma carga.

Si se cumple, la falla se informa como posible límite de la notebook.

## Cómo se comprueba que no se perdió nada

- **Con el generador:** evento por evento contra lo esperado, como en la etapa 2.
- **Con los adaptadores:** se detienen los simuladores, se espera a que se vacíe todo y se comparan los contadores: leídas, enviadas,
  publicadas y escritas iguales, sin descartes ni rechazos, y la misma cantidad de puntos en la base.

## Piezas

| Archivo | Qué es |
|---|---|
| `cmd/persistencia/histograma.go` y su prueba | Histograma y `GET /latencias` |
| `cmd/persistencia/main.go`, `lote.go` | `ESPERA_LOTE` y las marcas de tiempo |
| `cmd/nucleo/main.go` | Etiqueta `instancia`, opcional |
| `cmd/generador-carga/` | Traído de la etapa 2, con el punto 5 |
| `docker-compose.ensayo.yml` | Puertos propios, generador y su mapeo |
| `docker-compose.reparto.yml` | Límites del paso 2, por variables; sin puerto fijo del núcleo para el paso 3 |
| `ensayos/capacidad/ensayo.py` | Una corrida: levanta, mide, compara, guarda y baja lo suyo |
| `ensayos/capacidad/reglas.py` | Las reglas de la spec y de este plan, sin Docker |
| `ensayos/capacidad/serie.py` | Encadena corridas y aplica esas reglas |
| `ensayos/capacidad/informe.py` | Tablas y figura, desde los datos guardados |

- **Proyecto de Compose propio,** `v2-capacidad`. Los scripts borran solo los volúmenes de ese proyecto, nunca los de otros ensayos.
- **CPU y memoria:** contadores del cgroup cada 5 s, leídos desde afuera como en `scripts/cgroup-recursos.ps1`, con un solo contenedor
  auxiliar que queda en marcha toda la corrida. Hace falta la serie, y no solo el final, para ver si `total_rss` llegó al 85 %.
- **Disco:** `write_bytes` de `/proc/1/io` en NATS e InfluxDB, a los 20 s y al final. Solo en las corridas de latencia, porque hay que entrar al
  contenedor. El `blkio` del cgroup no trae contadores en esta PC.
- **Cada corrida guarda** el commit, los archivos modificados, los límites efectivos y los datos crudos. No pisa una anterior.

## Orden y tiempo

La serie corre sola, en tandas. Después de la primera se frena para ver qué se agotó. Con 2 min de preparación por corrida:

| Tanda | Corridas | Tiempo |
|---|---|---|
| A1. Límites de la tesis | 3 escalones, si falla 1.000, y 2 repeticiones | 45 min |
| A2. Reparto nuevo | 3 escalones, si falla el tercero, y 2 repeticiones | 45 min |
| B1. Latencia | 8 de candidatos y 8 de confirmación | 1 h 10 min |
| B2. Escalón y corte con el elegido | 2 | 25 min |
| A3. Dos copias | 1 y 2 repeticiones | 30 min |

Agregado del 31/12/2026: `a1-causa` repite 1.600 y busca el escalón que falla dos veces; `b1-20ms` completa 3 corridas de 100 y de 20 ms. Sus
conclusiones van en archivos propios, y `serie.py` no vuelve a correr una tanda que ya tiene la suya. Orden: `a1-causa`, A2, A3 y `b1-20ms`.

En total, unas 3 h 35 min si no se repite nada. A3 va última porque es lo primero que se recorta.

## Riesgos

- **El generador comparte la PC con el sistema.** El punto 5 separa los dos límites.
- **Otro contenedor en marcha cambia los resultados.** `serie.py` no empieza si encuentra uno ajeno; no lo detiene.
- **El script tiene un error a mitad de la serie.** La prueba corta recorre antes todos los tipos de corrida.
