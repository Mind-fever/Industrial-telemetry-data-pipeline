# A13. Análisis de métricas y resultados: corridas y evidencia

El entregable es `metrics-analysis.md`. Este README dice dónde está la evidencia de cada resultado y guarda el detalle técnico que no entra en el capítulo. Las herramientas (qué hace cada script, sus pruebas, la prueba corta y la revisión de Codex) están en `scripts/README.md`, sección "A13, paso 1".

## Corridas del entregable

| Carpeta | Qué es | Revisión registrada | Qué permite verificar |
|---|---|---|---|
| `2026-12-03_005138-regimen-60min-corrida-1-intento-1` | Corrida nominal 1, proyecto `ensayo-a13-1-i1` | `f04d7cc` | Columna 1 de 13.3, 13.4 y 13.5 |
| `2026-12-03_020200-regimen-60min-corrida-2-intento-1` | Corrida nominal 2, `ensayo-a13-2-i1` | `f04d7cc` | Columna 2 |
| `2026-12-03_031208-regimen-60min-corrida-3-intento-1` | Corrida nominal 3, `ensayo-a13-3-i1` | `f04d7cc` | Columna 3 |
| `2026-12-03_122718-lectura-a12-corte-y-recuperacion` | Lectura de las cinco corridas de A12, solo con archivos | (script en la carpeta) | Tabla de la segunda parte de 13.4 y 13.6 |
| `figura-13-1.py`, `figura-13-1-recursos.png` | Figura 13.1 | | 13.5 |

**Revisión:** las tres corridas registraron `f04d7cc`, con 1, 2 y 3 "archivos con cambios sin commit". Esos archivos son las carpetas de evidencia de la misma serie, que todavía no estaban commiteadas: cada corrida cuenta la suya y las anteriores. `git status` al terminar la serie no mostró nada más. El código y los scripts eran los de `f04d7cc`.

**Corrida e intento:** las tres midieron en su primer intento. Cada carpeta tiene `intento.txt` (corrida, intento, proyecto y duraciones) y una copia del lanzador con el que se corrió (`regimen.ps1`).

**Condiciones de la estación:** antes de cada intento, el lanzador comprobó las condiciones de la estación y que no hubiera otros contenedores en marcha. Los datos del equipo y de Docker están en `estacion.txt`.

## Cómo se reproduce una corrida

Desde la raíz del repositorio, en PowerShell 5.1, con Docker Desktop abierto y sin otros contenedores en marcha. Se usa un proyecto nuevo, así Compose crea volúmenes nuevos. Los proyectos de la serie (`ensayo-a13-1-i1` a `ensayo-a13-3-i1`) conservan sus volúmenes como evidencia y no se reutilizan. Antes de levantar, la lista de volúmenes del proyecto tiene que estar vacía y `docker volume ls` tiene que terminar con código 0.

```powershell
$p = 'ensayo-a13-reproduccion-1'
docker volume ls --filter "label=com.docker.compose.project=$p" --format '{{.Name}}'
$env:COMPOSE_PARALLEL_LIMIT = '1'
docker compose -p $p up -d --build --wait
$c = .\scripts\nueva-corrida.ps1 -Base docs\validation\metrics-analysis -Escenario regimen-60min-reproduccion-1
.\scripts\corrida-regimen.ps1 -Carpeta $c -Proyecto $p -SegundosEstabilizacion 300 -SegundosMedicion 3600
docker compose -p $p stop
```

Este bloque reproduce la medición, que se hace con los scripts del repositorio. La serie se lanzó como tarea programada con la ventana visible, y el lanzador archivado en cada carpeta (`regimen.ps1`) agrega las comprobaciones previas y los reintentos con un proyecto nuevo. Ese lanzador usa además un auxiliar de controles de la estación que no forma parte del repositorio, así que no se puede correr tal cual desde una copia limpia. El análisis se puede repetir sin servicios: se copian las entradas guardadas a una carpeta nueva y se corre ahí `analizar-regimen.ps1 -Carpeta <carpeta nueva>`. Así se hicieron los reprocesos del paso 1 (ver `scripts/README.md`).

## Dónde se ve cada resultado

Los mismos archivos en cada carpeta nominal:

| Resultado | Archivo |
|---|---|
| Ventana nominal, intervalo del cgroup y cada paso de la corrida | `linea-de-tiempo.csv` |
| Resumen de las tres preguntas, con coberturas y ausencias | `regimen.txt` |
| Eventos por segundo por etapa, con la cobertura | `regimen-tasas.csv` |
| Latencia por fuente y por ventana | `regimen-latencia.csv`, `regimen-latencia-ventanas.csv` |
| Recursos por componente (muestreo y cgroup) | `regimen-recursos.csv` |
| Observaciones ausentes (ninguna en las tres) | `regimen-ausencias.csv` |
| Muestreo de `docker stats`, con hora de pedido y de fin de cada toma | `recursos.csv` |
| Lecturas del cgroup, tal como llegaron | `cgroup-inicio.csv`, `cgroup-fin.csv` y sus `-crudo.txt` |
| Contadores, latencia y conteo de telemetría consultados en InfluxDB | `influx-contadores.csv`, `influx-latencia.csv`, `influx-telemetria-conteo.csv`, respuestas crudas en `influx-regimen/` |
| Terminaciones por falta de memoria | `cobertura-oom.txt`, `eventos-oom.csv` |
| Configuración efectiva (streams, límites, imágenes) | `comprobacion.txt`, `contenedores.csv`, `jetstream.json` |
| Equipo y Docker | `estacion.txt` |
| Resultado de la corrida | `corrida-regimen.txt`, `codigo-orquestador.txt` |

## Ventanas e intervalos

| Corrida | Ventana nominal (estación) | Intervalo del cgroup (lecturas externas) | Cobertura de tasas y latencia |
|---|---|---|---|
| 1 | 00:57:00,922 a 01:57:00,932 (3.600,010 s) | 00:57:01,862 a 01:57:02,471 (3.600,14 s de `/proc/uptime`) | 3.589,757 s (99,72 %) |
| 2 | 02:07:23,063 a 03:07:23,072 (3.600,009 s) | 02:07:24,067 a 03:07:24,529 (3.599,99 s) | 3.589,797 s (99,72 %) |
| 3 | 03:17:34,688 a 04:17:34,696 (3.600,008 s) | 03:17:35,536 a 04:17:36,122 (3.600,23 s) | 3.589,794 s (99,72 %) |

La CPU media del cgroup corresponde a su intervalo, que empieza y termina alrededor de 1 s después de cada marca. El muestreo y el pico conjunto usan solo las tomas que empiezan y terminan dentro de la ventana nominal: 427 por corrida, con una toma por corrida que cruzó un borde y quedó afuera.

## Memoria: qué mide cada cifra

- **`docker stats`** (columna "memoria máxima" de 13.5). En esta estación, con cgroup v1, informa `memory.usage_in_bytes` menos `total_inactive_file` de `memory.stat`, la caché inactiva de archivos. Se comprobó el 02/12/2026 con lecturas pareadas (`scripts/README.md`).
- **Máximo histórico del cgroup** (`memory.max_usage_in_bytes`). Es el uso total desde que se creó el contenedor, con la caché de archivos y la memoria del kernel, y no se puede reiniciar. Las dos lecturas las hizo un contenedor auxiliar descartable, que montó la jerarquía de cgroups en solo lectura y solo leyó los archivos. No reinició ni alteró ningún contador, y no creó procesos dentro de los contenedores medidos, así que el máximo histórico se conservó entre la lectura de inicio y la de fin. En InfluxDB llegó a 161,8, 71,1 y 71,7 MiB en las tres corridas, contra 72,4, 57,1 y 59,4 MiB de `docker stats`. En cgroup v1 la caché cuenta contra el límite, pero el kernel la libera cuando hace falta. Un máximo histórico alto no indica falta de memoria.
- **Encuentros con el límite** (`failcnt`) y **terminaciones por falta de memoria** (`oom_kill`) son dos contadores distintos. Un encuentro con el límite es una carga de memoria que chocó con el límite y obligó a liberar caché. Una terminación es un proceso matado. En las tres corridas los dos quedaron en 0 para los siete contenedores.
- **Qué muestran las lecturas del cgroup al inicio y al fin.** Cada lectura da el máximo histórico en ese momento y, además, el uso total, la caché y la memoria propia de los procesos (`rss`). No dice cuándo se alcanzó el máximo ni qué parte de él era caché.
  - **Corrida 1:** el máximo del núcleo pasó de 23,1 a 28,0 MiB, y el de la persistencia, de 25,8 a 28,8 MiB. En la lectura de fin, el núcleo usaba 18,2 MiB (7,4 de caché y 9,5 de `rss`) y la persistencia 20,0 MiB (7,7 de caché y 11,2 de `rss`).
  - **Corridas 2 y 3:** en la lectura de fin, la caché de los cuatro componentes propios era de 0,0 MiB, y sus máximos quedaron entre 11,8 y 21,5 MiB.

  Los valores de las seis lecturas están en `cgroup-inicio.csv` y `cgroup-fin.csv` de cada corrida, en las columnas `mem_max_usage_in_bytes`, `mem_usage_in_bytes`, `stat_total_cache` y `stat_total_rss`.
- **Pico conjunto.** Es la suma de los seis componentes del middleware en una misma toma, solo en tomas enteras dentro de la ventana con datos válidos de los seis, y de esas sumas la mayor. Fue de 141,9 MiB a las 01:56:44,829 (corrida 1), 131,3 MiB a las 03:05:50,794 (corrida 2) y 132,1 MiB a las 04:17:28,087 (corrida 3).

## Lectura de A12: corte y recuperación

`2026-12-03_122718-lectura-a12-corte-y-recuperacion` lee de cada carpeta de A12 `corte.csv`, `hitos.csv`, `vaciado-adaptadores.csv`, `linea-de-tiempo.csv`, `recursos.csv` y `metricas-bus.txt`. La captura del bus coincide con InfluxDB en las cinco corridas, según `metricas-corte.txt`. No se levantó ningún servicio. Las definiciones y los picos por hora de pedido están en su `LEEME.txt`, y el detalle completo en `lectura-a12.txt` y los CSV.

**Rótulos:**
- Una ventana de latencia que se superpone con la recuperación se rotula "superpuesta con la recuperación". Sus conteos y su p95 son los de la ventana completa de 10 s, que puede empezar antes de la orden de restablecimiento o terminar después del fin de la recuperación.
- Una toma de `docker stats` se ubica por su hora de pedido, porque los `recursos.csv` de A12 no tienen hora de fin.

**Relojes:** las fases salen del reloj de la estación y las ventanas, del de Docker. La diferencia entre los dos se acotó solo en el escenario 3 de A12, entre −0,50 y +0,40 s alrededor del restablecimiento. En las otras cuatro corridas no se midió.

**Ventanas del corte:** en todas hubo una muestra de la persistencia cada 10 s, y ni su contador de eventos escritos ni el de respuestas 204 de InfluxDB para telemetría (`escrituras_204`) cambiaron. Esto se comprobó el 03/12/2026 sobre `metricas-bus.txt`: aumento 0 en las dos columnas, en las 595 ventanas completas del corte de las cinco corridas. Son "sin escrituras observadas": la persistencia no recibió ningún 204. No se afirma que InfluxDB no haya completado alguna escritura tardía en una pausa, algo que A12 dejó indeterminado. Ninguna ventana quedó "sin evidencia": no hubo dos tomas separadas por más de 15 s ni reinicios.

**Cantidad de ventanas por corrida** (pasaron del capítulo a este README):

| Corrida | Ventanas completas del corte, por fuente | Ventanas que se superponen con la recuperación, con escrituras | Fin de la recuperación usado |
|---|---|---|---|
| Escenario 1, detención | 359 | 2 | Cruce del piso de confirmación, entre 15,2 y 15,8 s |
| Pausa 1 | 59 | 1 | Cruce del piso, entre 2,0 y 2,6 s |
| Pausa 2 | 59 | 1 | Cruce del piso, entre 2,0 y 2,5 s |
| Pausa 3 | 59 | 1 | Cruce del piso, entre 2,0 y 2,5 s |
| Escenario 3, saturación | 59 | 2 | Cruce del piso entre 4,54 y 5,06 s; recuperación extendida hasta que los dos adaptadores informaron 0 pendientes, a los 19,5 s |

Los intervalos del cruce salen de `hitos.csv` de cada corrida de A12: en las pausas, 2.036 a 2.561 ms, 1.985 a 2.516 ms y 2.014 a 2.544 ms.

**Ventanas que se superponen con la recuperación, por fuente:**

| Corrida | Ventana (Docker) | Fuente | Eventos | Media | p95 de la ventana | Máximo |
|---|---|---|---|---|---|---|
| Escenario 1 | 20:29:12,119 a 20:29:22,121 | las dos | sin escrituras observadas | | | |
| Escenario 1 | 20:29:22,121 a 20:29:32,117 | Modbus | 60.690 | 2.599,7 s | 3.506,7 s | 3.606,5 s |
| Escenario 1 | 20:29:22,121 a 20:29:32,117 | MQTT | 60.720 | 2.599,8 s | 3.507,2 s | 3.608,0 s |
| Escenario 1 | 20:29:32,117 a 20:29:42,118 | Modbus | 48.042 | 793,7 s | 1.511,3 s | 1.591,0 s |
| Escenario 1 | 20:29:32,117 a 20:29:42,118 | MQTT | 48.030 | 793,5 s | 1.510,8 s | 1.590,6 s |
| Pausa 1 | 22:10:51,801 a 22:11:01,796 | las dos | sin escrituras observadas | | | |
| Pausa 1 | 22:11:01,796 a 22:11:11,795 | Modbus | 18.420 | 298,0 s | 573,7 s | 603,6 s |
| Pausa 1 | 22:11:01,796 a 22:11:11,795 | MQTT | 18.420 | 298,3 s | 574,0 s | 604,0 s |
| Pausa 2 | 22:37:11,710 a 22:37:21,707 | Modbus | 18.176 | 301,0 s | 572,7 s | 602,7 s |
| Pausa 2 | 22:37:11,710 a 22:37:21,707 | MQTT | 18.180 | 301,4 s | 573,1 s | 603,1 s |
| Pausa 3 | 23:03:21,614 a 23:03:31,612 | Modbus | 18.180 | 301,1 s | 572,9 s | 602,8 s |
| Pausa 3 | 23:03:21,614 a 23:03:31,612 | MQTT | 18.180 | 301,3 s | 573,1 s | 603,1 s |
| Escenario 3 | 03:07:30,497 a 03:07:40,496 | las dos | sin escrituras observadas | | | |
| Escenario 3 | 03:07:40,496 a 03:07:50,496 | Modbus | 10.045 | 441,1 s | 590,9 s | 607,0 s |
| Escenario 3 | 03:07:40,496 a 03:07:50,496 | MQTT | 10.280 | 437,4 s | 590,3 s | 606,2 s |
| Escenario 3 | 03:07:50,496 a 03:08:00,496 | Modbus | 2.220 | 193,0 s | 275,9 s | 279,7 s |
| Escenario 3 | 03:07:50,496 a 03:08:00,496 | MQTT | 1.990 | 183,0 s | 269,0 s | 271,9 s |

La recuperación va de la orden de restablecimiento al cruce del piso de confirmación. En el escenario 3 se extiende hasta que los dos adaptadores informaron pendientes en 0, a los 19,5 s. Un evento reentregado después de una escritura confirmada puede aportar dos observaciones: la persistencia mide al confirmar, no por identidad.

**Recursos y muestreo en A12:**
- Cada toma empezó a unos 13,3 a 13,5 s de la anterior. En el escenario 1 la separación media fue de 13,4 s y la máxima de 16,8 s.
- **Pausas:** ninguna toma se pidió dentro de su recuperación, de unos 2,5 s. La última pedida antes fue a −10,0 s, −0,3 s y −0,2 s, y la primera pedida después, a +3,4 s, +12,7 s y +13,0 s.
- **Escenario 1:** una toma pedida a +3,2 s (20:29:25,095).
- **Escenario 3:** dos tomas, pedidas a +5,0 y +18,5 s. En la de +5,0 s, los seis componentes usaban 0,825 núcleos y 135,6 MiB, con el núcleo en 0,243 y NATS en 0,238.

**Picos conjuntos de memoria por fase,** identificados por la hora de pedido de la toma:

| Corrida | Antes | Corte | Pedida durante la recuperación | Después |
|---|---|---|---|---|
| Escenario 1 | 106,3 MiB, 19:29:12,847 | sin tomas con los seis (InfluxDB detenido) | 152,6 MiB, 20:29:25,095 (+3,2 s) | 199,2 MiB, 20:31:00,155 (+98,2 s) |
| Pausa 1 | 190,4 MiB, 22:00:49,311 | 226,5 MiB, 22:10:51,802 (−10,0 s) | ninguna toma | 232,2 MiB, 22:11:58,420 (+56,7 s) |
| Pausa 2 | 225,9 MiB, 22:26:37,986 | 245,5 MiB, 22:37:18,565 (−0,3 s): toma de borde | ninguna toma | 244,6 MiB, 22:38:11,699 (+52,8 s) |
| Pausa 3 | 226,8 MiB, 22:52:08,130 | 249,7 MiB, 23:01:01,747 (−147,2 s) | ninguna toma | 232,6 MiB, 23:04:22,010 (+53,1 s) |
| Escenario 3 | 106,1 MiB, 02:57:25,579 | sin tomas con los seis (InfluxDB detenido) | 135,6 MiB, 03:07:44,946 (+5,0 s) | 130,1 MiB, 03:12:27,875 (+287,9 s) |

**El pico de 245,5 MiB de la pausa 2 corresponde a una toma de borde.** Se pidió 0,3 s antes de la orden de restablecimiento, y en la pausa 3 hay otra igual, pedida 0,2 s antes. En esas filas, el estado de InfluxDB figura en pausa, porque se lee con `docker inspect` antes de la toma. Sin embargo, `docker stats` le asigna 8,2 % y 8,9 % de CPU, que un proceso en pausa no puede usar. NATS tiene 0,29 y 0,26 núcleos y la persistencia 0,245 y 0,244. Todo indica que la medición ocurrió con la base ya reanudada. No se puede fijar su intervalo, porque falta la hora de fin. Por eso el capítulo no usa esas tomas, y el pico de la pausa 2 no se presenta como un pico del corte.

**Por qué las pausas no se comparan entre sí ni con 13.5:**
- Las tres corrieron seguidas sobre el mismo despliegue que el escenario 1, así que la memoria de partida sube: InfluxDB tenía 74, 102 y 104 MiB al empezar cada una.
- Las corridas de A12 tenían capturas de red en marcha. En el "antes" del escenario 1, la latencia media de Modbus fue de 84 ms, con un máximo de 655 ms.

## Figura 13.1

`figura-13-1.py` lee `regimen-recursos.csv` de las tres corridas nominales y escribe `figura-13-1-recursos.png`, sin sobrescribir. Con `--salida` escribe en otra ruta. Para regenerarla fuera del repositorio y compararla, desde la raíz, con Python 3.12.7 y matplotlib 3.9.2:

```powershell
python -X utf8 docs/validation/metrics-analysis/figura-13-1.py --salida $env:TEMP\figura-13-1-regenerada.png
Get-FileHash docs\validation\metrics-analysis\figura-13-1-recursos.png, $env:TEMP\figura-13-1-regenerada.png
```

El 03/12/2026, la imagen regenerada fuera del repositorio tuvo el mismo SHA-256 que la guardada: `b392fde4d5377968841f4f5ef1b9f82607fd6089846f9a57e7f7c039d7b16845`. Los colores son los tres primeros de la paleta categórica validada con el skill de visualización (verificada para daltonismo). El tercero queda por debajo de 3:1 de contraste con el fondo, y la tabla de 13.5 da los mismos valores.

## Nombres en el entregable y en la evidencia

| En el capítulo | En la evidencia |
|---|---|
| Ventana nominal | "Inicio de la medición" y "Fin de la medición" en `linea-de-tiempo.csv` |
| Intervalo del cgroup | "Lectura externa del cgroup" (inicio y fin) en `linea-de-tiempo.csv` |
| Lecturas de los adaptadores | `leidas` |
| Eventos publicados por el núcleo | `publicadas` |
| Eventos escritos por la persistencia | `escritos` (stream `telemetria`) |
| Eventos pendientes del consumidor | `pendientes` de `persistencia` en `consumidores.csv` |
| CPU media | `cgroup_cpu_media_nucleos` |
| Memoria máxima | `memoria_max_muestreada_mib` |
| Frenado por la cuota | `periodos_frenados_pct` (`nr_throttled` sobre `nr_periods`) |
| Encuentro con el límite de memoria | `encuentros_con_el_limite` (`failcnt`) |
| Terminación por falta de memoria | `oom_kill` |
| Ventanas sin escrituras observadas | clase `sin escrituras observadas` en `latencia-ventanas.csv` de la lectura de A12 |

## Límites

- Tres corridas de una hora con la carga de A8. No se buscó la carga máxima ni se midió la latencia por evento: la persistencia resume cada 10 s.
- Una estación x86 con Docker Desktop sobre WSL2. Las cuotas se aplican por software y no reproducen el procesador ARM ni el almacenamiento del CM4.
- En A12, el muestreo no tiene hora de fin ni contadores del cgroup. El consumo durante las recuperaciones de las pausas no quedó observado. La observación de la persistencia en su cuota durante la recuperación del escenario 1 es una sola medición instantánea.
