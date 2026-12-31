# 003. Resultados

Ensayos del 31/12/2026, con las reglas de la [spec](spec.md), fijadas antes de medir, y su agregado, escrito después
de la primera noche y antes de repetir. Son 27 corridas, todas válidas: 26 se sostuvieron y una falló.
La prueba corta, previa, no cuenta.
Todas las tablas están en [tablas.md](../../../ensayos/capacidad/resultados/tablas.md), y los datos crudos de cada corrida, al lado.
De la comparación con la base se guardó el resultado, no los puntos.

**En corto:**

- Con los límites de la tesis, del núcleo en adelante, sostuvo **1.200 ev/s durante 15 minutos**, 20 veces la carga nominal, sin perder
  eventos.
- Con el doble de CPU en el núcleo, sostuvo **2.400 ev/s durante 15 minutos**. Es la carga más alta que se probó.
- **No se encontró el límite ni su causa.** No se puede decir que duplicar la CPU duplicó la capacidad: con los límites de la tesis,
  2.400 ev/s también se sostuvo, una sola vez y 5 minutos.
- La mayor parte de la latencia es la espera para juntar un lote. Con 20 ms en lugar de 100, a 60 ev/s la media baja de 68 a 26 ms.

![Resultado de cada corrida de capacidad y latencia media por tramo](../../../ensayos/capacidad/resultados/figura.png)

## Qué se midió

- **Capacidad:** del núcleo en adelante. Un generador manda las lecturas por HTTP directo al núcleo, sin los adaptadores.
- **Latencia a 60 ev/s:** con los simuladores y los dos adaptadores, desde la hora de la lectura hasta que InfluxDB confirma la escritura.
- **Los primeros 20 s no cuentan para la latencia.** En la corrida que falló, ahí cayó el atraso mayor: su latencia no lo muestra.
- **Dónde:** una notebook x86 con Docker, enchufada y con InfluxDB como base. El generador corrió en la misma notebook.

## Capacidad

Un escalón se confirma con 3 corridas de 3, dos de 5 minutos y una de 15. Los demás se informan, pero no son una capacidad.

| CPU del núcleo | ev/s | Corridas | Resultado | Latencia media | p95 | Memoria de NATS, máx. |
|---|---|---|---|---|---|---|
| 0,25 (tesis) | 600 | 1 de 5 min | sostuvo | 62 ms | 110 ms | 39 % |
| 0,25 | 800 | 1 de 5 min | sostuvo | 74 ms | 135 ms | 40 % |
| 0,25 | 1.000 | 1 de 5 min | sostuvo | 79 ms | 146 ms | 46 % |
| 0,25 | **1.200** | 2 de 5 min y 1 de 15 | **confirmado, 3 de 3** | 77 a 94 ms | 144 a 162 ms | 51 a 59 % |
| 0,25 | 1.600 | 2 de 5 min | **falló una** y sostuvo una | 139 y 88 ms | 293 y 156 ms | 73 y 72 % |
| 0,25 | 2.000 | 1 de 5 min | sostuvo, sin confirmar | 100 ms | 183 ms | 84 % |
| 0,25 | 2.400 | 1 de 5 min | sostuvo, sin confirmar | 135 ms | 371 ms | 84 % |
| 0,50 | 1.600 | 1 de 5 min | sostuvo | 67 ms | 120 ms | 76 % |
| 0,50 | 2.000 | 1 de 5 min | sostuvo | 72 ms | 132 ms | 79 % |
| 0,50 | **2.400** | 2 de 5 min y 1 de 15 | **confirmado, 3 de 3** | 77 ms | 142 a 143 ms | 84 a 94 % |

En ninguna de estas corridas faltó, sobró ni cambió un evento, y no hubo reintentos. En la de 15 minutos a 2.400 ev/s se guardaron 2.160.000 de 2.160.000.

### La falla de 1.600

La primera corrida de 1.600 falló porque el generador se atrasó 4,3 s, y el máximo permitido es 1 s. Tenía ocupados sus
64 lugares para peticiones a la vez y, por la regla, eso cuenta como falla del sistema. Sus 480.000 eventos quedaron guardados.
Los dos atrasos coincidieron con picos de CPU de la notebook. Por la regla del agregado se repitió una vez, y la repetición se
sostuvo con 0,3 s de atraso. Eso no prueba que la notebook haya sido la causa. El confirmado sigue siendo 1.200, como se fijó antes de repetir.

### Qué no se puede concluir

- **Que la CPU del núcleo sea el límite.** Con 0,25 el núcleo usó casi toda su cuota desde 800 ev/s, y aun así sostuvo cargas mayores. Con
  0,50, el límite lo frenó en más del 96 % de los períodos y sostuvo 2.400. Estar frenado no alcanza para decir que llegó a su límite.
- **Cuánta capacidad suma duplicar la CPU.** La serie terminó en 2.400 sin que un escalón fallara dos veces.
- **Que los límites de la tesis alcancen para 2.400.** Hay una sola corrida de 5 minutos, con 0,87 s de atraso, cerca del máximo.

Lo que sí se observó con más CPU es menos latencia a la misma carga. A 2.400 ev/s, el tramo de la lectura a la cola pasó de 73 a 15 o 16 ms.
Son una corrida contra tres.

### Riesgo: la memoria de NATS

En la corrida de 15 minutos a 2.400 ev/s, la memoria de NATS llegó a **180 de 192 MiB, el 94 %**. Si la corrida hubiera fallado, nuestra
regla la habría marcado como el recurso agotado, porque pasó el 85 %. No falló: subió durante los primeros minutos y, desde el minuto 5, osciló entre 134 y 180 MiB.

Es un candidato a próximo límite, **sin probar**. También pesa sobre los 2.400 ev/s con los límites de la tesis: NATS tenía la misma memoria, y
esa corrida duró 5 minutos y llegó al 84 %. No se sabe si iba a subir más: en la de 15 minutos, el máximo fue a los 8.

## Latencia

A 60 ev/s, 3 corridas de cada espera, con los adaptadores. Acá las pérdidas se controlaron con los contadores de cada componente y la
cantidad de puntos en la base, y coinciden:

| Espera | Media | p95 | Espera en la cola y del lote | Escrituras por s | CPU de los seis servicios |
|---|---|---|---|---|---|
| 100 ms | 67 a 69 ms | 115 a 117 ms | 52 a 53 ms | 1,8 a 2,4 | 0,107 a 0,117 núcleos |
| 20 ms | 25 a 28 ms | 40 a 48 ms | 12 ms | 3,3 a 3,7 | 0,160 a 0,163 núcleos |

**La espera por defecto queda en 100 ms.** Con la regla fijada antes de medir, ningún valor cumplió en las dos cargas:

| Espera, a 600 ev/s, 1 corrida | Media | p95 (objetivo: menos de 50) | CPU de más (tope: 0,05) |
|---|---|---|---|
| 100 ms | 63 ms | 112 ms | |
| 50 ms | 70 ms | 183 ms | 0,101 |
| 20 ms | 31 ms | 74 ms | 0,134 |
| 10 ms | 25 ms | 68 ms | 0,179 |

La corrida de 50 ms tuvo tres picos de CPU de la notebook mientras se medía. No se repitió.

**20 ms queda como opción configurable** (`ESPERA_LOTE`):

- **A 60 ev/s** cumple el objetivo en las tres corridas. Suma 0,048 núcleos en promedio, apenas debajo del tope de 0,05.
- **A 600 ev/s** supera el tope, con 0,134 núcleos más, y no llega al objetivo de p95.
- **No se probó con un corte de la base.**

El agregado de la spec decía que 20 ms supera el tope. Salía de la primera corrida a 60 ev/s (0,056); con las tres, el promedio queda justo por debajo.

## Las hipótesis

| Hipótesis | Resultado |
|---|---|
| 1. La CPU del núcleo se agota cerca de 800 ev/s | Usa casi toda su cuota desde ahí, pero eso no impidió sostener más: se confirmó 1.200 |
| 2. La memoria de NATS se agota cerca de 1.100 ev/s | No. A 1.200 llegó al 59 %. A 2.400 llegó al 94 %, sin fallar |
| 3. Unos 50 ms de la latencia son la espera del lote | Sí. Ese tramo dura 52 a 53 ms con la espera de 100, y 12 ms con la de 20 |
| 4. Cada adaptador limita su fuente, no el total | No se midió |

## Lo que no se hizo

- **Dos copias del núcleo (paso 3):** pedía una causa identificada, y no la hubo.
- **Corte de la base y capacidad con otra espera (B2):** solo correspondían si se elegía un valor distinto de 100 ms.
- **Más de 2.400 ev/s, más de 15 minutos, equipos ARM y otra base de datos.**
- **Sin explicar:** a 600 ev/s el núcleo usó entre 0,22 y 0,25 núcleos, y en la etapa 2 había usado de 0,18 a 0,19.

## Cómo rehacer las tablas

No vuelve a medir: lee lo guardado.

```powershell
python ensayos/capacidad/informe.py
```
