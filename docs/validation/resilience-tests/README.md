# A12. Ensayos de resiliencia e inyección de fallas: corridas y evidencia

El entregable es `resilience-tests.md`. Este README dice dónde está la evidencia de cada resultado. Las herramientas (qué hace cada script, sus pruebas y sus límites) están en `scripts/README.md`, secciones "A12, paso 1" y siguientes.

## Corridas del entregable

| Carpeta | Escenario | Revisión registrada al cierre | Qué permite verificar |
|---|---|---|---|
| `2026-12-01_192611-escenario1-stop-60min` | 1: detención de 60 min, `ensayo-a12` | `c15975e` | Capacidad (12.3), 241.680 de 241.680 identidades y tramos, hitos de recuperación, métricas del corte (12.7), Figura 12.1 |
| `2026-12-01_215826-escenario2-pausa-10min-corrida-1` | 2: pausa de 10 min, corrida 1, `ensayo-a12` | `98cba5b` | Columna 1 de la tabla de 12.4, reentregas y un punto por identidad (12.7) |
| `2026-12-01_222448-escenario2-pausa-10min-corrida-2` | 2: corrida 2 | `98cba5b` | Columna 2 de 12.4 |
| `2026-12-01_225100-escenario2-pausa-10min-corrida-3` | 2: corrida 3 | `98cba5b` | Columna 3 de 12.4 |
| `2026-12-02_025511-escenario3-saturacion-4mib-buffer3600-600s` | 3: saturación, `ensayo-a12-saturacion` | `1e74da8`. El decodificador con la regla de copias TCP quedó versionado en `a8743a6` | Fases y Figura 12.2 (12.5), balance por fuente y pérdida posterior (12.6), métricas (12.7) |

Las cinco corridas registraron cambios locales al cierre. Las tres corridas del escenario 2 usaron el mismo despliegue que el escenario 1.

## Dónde se ve cada resultado

Los mismos archivos en cada carpeta:

| Resultado | Archivo |
|---|---|
| Corte pedido y efectivo, resultado de la corrida | `corrida-corte.txt` |
| Identidades esperadas y persistidas por fuente | `porcentaje.txt`, `esperadas.csv`, `persistido.csv` |
| Tramos, sobrantes, identidades con más de un punto, vaciado, balances, primer fallo de escritura | `analisis-corte.txt`, `tramos.csv`, `vaciado-adaptadores.csv` |
| Hitos de recuperación, con el reloj de cada uno | `hitos.txt` y `hitos.csv`, y la orden del corte en `corte.csv` |
| Ocupación de los streams cada 5 s | `streams.csv` |
| Métricas del bus contra InfluxDB, series por componente, picos de los streams | `metricas-corte.txt`, `metricas-series.csv`, `metricas-streams.csv` |
| Muestras de métricas tal como pasaron por el bus | `metricas-bus.txt` |
| Contadores al empezar y al terminar | `contadores-inicio.csv`, `contadores-fin.csv` |
| Capturas de red y su estado | `captura-nucleo.txt` y `.pcap.gz`. En el escenario 3, además `captura-adaptador-modbus.txt`, `.pcap.gz`, `registros-modbus.csv` y `copias-tcp-adaptador-modbus.csv` |
| Lo publicado en el broker | `mqtt-broker.txt` |
| Terminaciones por falta de memoria | `cobertura-oom.txt`, `eventos-oom.csv` |
| Configuración efectiva (streams, límites, imágenes) | `comprobacion.txt`, `jetstream.json`, `contenedores.csv` |
| Logs de los componentes durante la ventana | `*-corrida.log` |

## Figura 12.2 y cifras de la saturación

La figura y las cifras de 12.5 y 12.6 que no salen directamente de `analisis-corte.txt` se generan con dos scripts guardados en la carpeta del escenario 3. Leen solo archivos de esa carpeta y se corren desde la raíz del repositorio con Python 3.12 y matplotlib 3.9.2:

```powershell
python docs/validation/resilience-tests/2026-12-02_025511-escenario3-saturacion-4mib-buffer3600-600s/figura-saturacion.py --salida "$env:TEMP\figura-saturacion-regenerada.png"
```

```powershell
python -X utf8 docs/validation/resilience-tests/2026-12-02_025511-escenario3-saturacion-4mib-buffer3600-600s/fases-y-perdida-posterior.py docs/validation/resilience-tests/2026-12-02_025511-escenario3-saturacion-4mib-buffer3600-600s 3600
```

`figura-saturacion.py` no sobrescribe `figura-saturacion.png`: sin `--salida`, se detiene con un aviso porque la imagen ya existe. El ejemplo escribe en una carpeta temporal para comparar sin tocar la evidencia.

**Datos que usa, todos en `docs/validation/resilience-tests/2026-12-02_025511-escenario3-saturacion-4mib-buffer3600-600s/`:**
- `streams.csv`: ocupación de `TELEMETRIA` y su capacidad.
- `metricas-bus.txt`: muestras de los adaptadores, una línea JSON por muestra, no CSV.
- `contadores-inicio.csv`: las descartadas de partida.
- `corte.csv` y `hitos.csv`: las dos órdenes.
- `linea-de-tiempo.csv`: la capacidad del buffer leída de los contenedores.

`fases-y-perdida-posterior.py` usa además `nucleo-corrida.log`, los logs de los adaptadores, `persistido.csv` y `registros-modbus.csv`. Su salida está en `fases-y-perdida-posterior.txt`.

## Reproducción

**Procedimiento de cada corrida (`corrida-corte.ps1`).**
1. Detiene los simuladores y espera a que los adaptadores informen cero pendientes y a que la persistencia confirme todo `TELEMETRIA`.
2. Lanza las capturas y espera el archivo de lista de cada una:
   - tcpdump 4.99.6 y tshark 4.6.9 en la red del núcleo y, en el escenario 3, también en la del adaptador Modbus;
   - `mosquitto_sub` en el broker;
   - la suscripción a `metricas.>`;
   - `/jsz` cada 5 s;
   - los eventos OOM de Docker.
3. Arranca los simuladores y deja dos minutos de operación normal.
4. Corta la base, la restablece y sigue cinco minutos desde la orden de restablecimiento.
5. Detiene los simuladores y espera el drenaje, con un plazo máximo de 3 min. No hubo terminaciones por falta de memoria en ninguna de las cinco corridas (`cobertura-oom.txt`).

**Nombres del entregable y de la evidencia:**

| En el entregable | En la evidencia |
|---|---|
| Stream de telemetría y stream de métricas | `TELEMETRIA` y `METRICAS` |
| Monitoreo de NATS | `/jsz` |
| "La base vuelve a responder" | Primer 204 de `/ping` |
| Contador de reentregas | `reentregas` de la persistencia, stream `telemetria` |
| Lecturas pendientes | `pendientes` de cada adaptador |

**Qué ejecutó cada corrida.** Cada carpeta guarda una copia del lanzador, con la línea exacta que llamó a `corrida-corte.ps1` (con `-Carpeta`, `-Proyecto` y el resto de los parámetros):
- Escenario 1: `lanzar-escenario1.ps1`, `-Proyecto ensayo-a12 -Modo detener -SegundosCorte 3600 -PlazoHitosSegundos 900`.
- Escenario 2: `escenario2.ps1`, `-Proyecto ensayo-a12 -Modo pausar -SegundosCorte 600`.
- Escenario 3: `escenario3.ps1`, `-Proyecto ensayo-a12-saturacion -Modo detener -SegundosCorte 600 -CapturarModbus -TelemetriaMaxBytes 4194304`.

**Cómo levantar los proyectos.** Desde la raíz del repositorio, con el entorno principal y el otro proyecto de ensayo detenidos (usan los mismos puertos). `ensayo-a12`, con las capacidades normales, en una sesión de PowerShell sin `TELEMETRIA_MAX_BYTES` ni `CAPACIDAD_BUFFER` definidas:

```powershell
docker compose -p ensayo-a12 up -d --build --wait
```

`ensayo-a12-saturacion`, en un proceso de PowerShell aparte, para que las dos variables queden solo en ese proceso. Se pasa como bloque de script (`{ }`): PowerShell 5.1 lo envía codificado y no se pierden las comillas (probado con un `echo`, la sesión que lo lanza queda sin las variables):

```powershell
powershell -NoProfile -Command { $env:TELEMETRIA_MAX_BYTES = '4194304'; $env:CAPACIDAD_BUFFER = '3600'; docker compose -p ensayo-a12-saturacion up -d --build --wait }
```

El comando con que se levantó `ensayo-a12-saturacion` no quedó guardado en la carpeta de la corrida. La configuración efectiva sí: la capacidad de `TELEMETRIA` en `comprobacion.txt` y `contenedores.csv`, y el buffer de cada adaptador en `contenedores.csv` y `linea-de-tiempo.csv`.

**La tasa usada para proponer las capacidades del escenario 3.** En `streams.csv` del escenario 1, `TELEMETRIA` pasó de 53.921 B a las 19:29:21.078 (la primera muestra posterior a la orden del corte) a 55.832.949 B a las 20:29:23.172 (el pico observado). El crecimiento de 55.779.028 B en 3.602,094 s da 15.485,17 B/s (60 eventos por segundo de unos 258 B), que en el entregable figura como 15.485 B/s. Con esa tasa, 4.194.304 B se llenan en 270,9 s, y un buffer de 3.600 lecturas a 30 por segundo en 120 s más.

## Notas de las corridas

**Figura 12.1 del informe (`figura-12-1-informe.png`, en la carpeta del escenario 1).** Se generó el 02/12/2026, después de la corrida, a partir de los datos históricos guardados en el volumen de InfluxDB de `ensayo-a12`, con solo InfluxDB y Grafana de ese proyecto arrancados y detenidos al terminar. Es el mismo panel ("Historial de escritura por stream", `salud.json`, sin cambios), con las mismas consultas, de 19:20 a 20:35 del 01/12 en hora de la estación, en tema claro y a 820 × 560 px CSS para que se lea a unos 15 cm de ancho. La captura original de la corrida, `tablero-despues-historial.png`, queda como evidencia. Antes se comprobó que el volumen tuviera los datos del rango (429 muestras de contadores por stream de la persistencia y 254.460 puntos de telemetría). Se regenera con `scripts/capturar-grafana.mjs` (Chrome sin ventana y CDP), panel 6 en `/d-solo/salud-pipeline`.

**Hitos y sondeo del piso.** Desde el primer `/ping` exitoso, `hitos-corte.ps1` consulta el piso de confirmación cada 500 ms, aparte del muestreo de `/jsz` cada 5 s, y guarda el inicio y el fin de cada lectura en `sondeo.csv`. El alcance de la secuencia objetivo queda acotado entre el inicio de la última lectura por debajo del objetivo y el fin de la primera que lo alcanza. Por eso el intervalo informado puede ser menor que 5 s.

**Primer fallo y reentregas, por corrida.** El primer fallo de escritura está en `analisis-corte.txt` y en `persistencia-corrida.log`. En el escenario 1 fue una conexión rechazada (0,420 s). En las tres pausas y en el escenario 3 fue un plazo vencido ("context deadline exceeded"). El aumento de `reentregas` es la diferencia del contador de la persistencia, stream `telemetria`, entre `contadores-inicio.csv` y `contadores-fin.csv`, con el mismo `arranque` en los dos extremos: 217.330 en el escenario 1, 14.530 en cada pausa y 36.500 en el escenario 3. El contador suma una por cada entrega con `NumDelivered` mayor que 1 (`cmd/persistencia/lote.go`), así que un mismo evento puede sumar varias. Las reentregas ocurren también durante el corte: en el escenario 1, la línea de contadores de `persistencia-corrida.log` de las 23:29:12Z (unos 10 s antes de la orden de restablecimiento) ya marca `reentregas=216330`, con `escritos=20160`. Ninguna carpeta tiene `identidades-varios-puntos.csv`, que `analizar-corte.ps1` escribe si alguna identidad tiene más de un punto.

**Ventana de captura del bus.** Los totales del bus contra InfluxDB (12.7) son de la ventana de captura del bus, cuyos extremos están en la línea "captura del bus" de `metricas-corte.txt`. En el escenario 1, por ejemplo, esa captura terminó a las 20:49:06, antes del cierre de la ventana general del análisis, a las 20:55:23. La ausencia de muestras de más en InfluxDB se comprobó entre un segundo después de quedar lista la captura y cinco segundos antes de su fin.

**Tablero.** El campo `tablero` de `corrida.txt` vale "cerrado" en las cinco corridas: es un valor fijo que el orquestador le pasa a `configuracion-efectiva.ps1`, no una observación. En los escenarios 2 y 3 no hay `tablero.csv`: el tablero se declaró cerrado. En el escenario 1, las aperturas para las capturas quedaron en `tablero.csv`. La de antes fue de 19:27:27 a 19:28:06, la de durante de 19:29:39 a 19:30:13 y la de después terminó a las 20:32:10. La apertura de la captura de después fue anterior a las 20:30:41, la hora de la primera imagen, y `tablero.csv` registra 20:31:56, la hora del comando (`LEEME.txt`). Lo que se veía durante el corte es `tablero-durante.png`, y las cantidades de `/jsz` de ese momento están en `streams.csv` (19:29:41). La captura de después del corte es `tablero-despues-historial.png`, y la Figura 12.1 del informe se generó después con el mismo panel (nota al principio de esta sección).

**Escenario 1, atraso al restablecer.** El piso de confirmación estaba en la secuencia 20.160 y la secuencia objetivo era la 236.430 (`hitos.csv`). Los 216.270 eventos de diferencia son los que se confirmaron en unos 15 s.

**Escenario 3, comparación entre relojes alrededor del restablecimiento.** La orden de restablecimiento se registra con el reloj de la estación. Los logs del núcleo y de la persistencia, las capturas y los timestamps de los datos usan el de Docker. El arranque de InfluxDB (State.StartedAt, reloj de Docker) quedó a +0,394 s de la orden, y tuvo que ocurrir entre la orden y el retorno de `docker compose start` (+0,893 s, reloj de la estación). Esos dos hitos acotan el desfase de Docker menos la estación, alrededor del restablecimiento, aproximadamente entre −0,50 y +0,40 s. Con ese margen:
- **503 por stream lleno.** La comparación directa de timestamps selecciona ocho, cuatro por fuente, el más cercano a +0,30 s de la orden y el último a +3,8 s. Se verifican en `nucleo-corrida.log` (líneas "publicación fallida (503)" con el motivo "maximum bytes exceeded") contra la orden en `hitos.csv`. Corresponden a seis identidades, y las seis terminaron persistidas (`persistido.csv`). Cuatro son posteriores al primer 204 de telemetría (06:07:41.987Z en `persistencia-corrida.log`), y esa comparación sí comparte el reloj de Docker.
- **MQTT.** En `persistido.csv`, las tandas de 30 lecturas con timestamp a −0,354 s, +0,646 s y +1,646 s de la orden faltan completas. Las de +0,646 s y +1,646 s quedan después de la orden aun con el margen. La de −0,354 s cae dentro del margen. Las de +2,646 s y +3,646 s están completas.
- **Modbus.** Con las marcas tal como se registraron, hay 300 respuestas completas en la red después de la orden (9.000 lecturas) y 8.940 identidades correctas con timestamp posterior, una diferencia nominal de 60. La respuesta más cercana quedó a −0,123 s de la orden, con 30 lecturas, dentro del margen: el recuento de ese tramo depende de dónde cae el límite.

**Escenario 3:**
- **503 y lecturas repetidas:** el núcleo respondió 673 veces 503 por el stream lleno (`rechazos_stream`): 337 de Modbus y 336 de MQTT. Cada 503 es un intento de enviar la primera lectura del buffer, que el adaptador repite una vez por segundo. Por eso la captura del núcleo tiene 49.328 lecturas para 48.655 identidades: 673 son repeticiones.
- **Copias TCP:** la captura Modbus tiene 17 copias TCP contadas aparte. Son 15 de la transacción 1027, que el adaptador mandó con el simulador ya detenido, y 2 de la 380 de la conexión 0, al empezar, en la conexión anterior al arranque del simulador. Los 2 pedidos sin respuesta son esos dos (la conexión 1 tiene otra transacción 380, con respuesta).

## Herramientas, pruebas y prueba corta

Las demás carpetas de esta actividad respaldan las herramientas y no los resultados del entregable. El detalle está en `scripts/README.md`.
- **Pruebas del paso 1:** suites de A12 y regresión de A11, prueba de escala, medición por etapas y pruebas del orquestador, del 30/11/2026.
- **Prueba corta de la saturación:** `2026-12-01_235734-prueba-saturacion-1mib-buffer600-120s` (1 MiB, buffer de 600, 120 s). Mostró las fases y cerró los dos balances. Quedó INCONCLUSO por 15 retransmisiones TCP de un pedido Modbus, y de ahí salió la regla de copias TCP.
- **Reprocesamientos de esa prueba con la regla:** `2026-12-02_003738-reproceso-prueba-saturacion-copias-tcp` y `2026-12-02_024803-reproceso-prueba-saturacion-copias-tcp`. El segundo es posterior a la revisión de Codex de la regla.
- **Suites con la regla:** `2026-12-02_002337` y `2026-12-02_003853` (A12), `2026-12-02_003336` (regresión de A11), y las finales `2026-12-02_023457` (A11, 79 casos sin fallas) y `2026-12-02_023812` (A12, 34 casos sin fallas).
