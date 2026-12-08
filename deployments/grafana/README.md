# Tableros de Grafana (`deployments/grafana`)

## Estado actual

**Qué es:** dos tableros de Grafana OSS 12.1.1 que leen de InfluxDB, fuera del camino del dato, con las métricas que publican los componentes propios. «Salud del pipeline» es la página de inicio: su primera fila muestra el estado actual, independiente del rango elegido, y las demás siguen el rango (historial de escritura, actividad, latencia de ingesta, errores, buffers y NATS). «Telemetría» tiene un panel por variable, con los nombres y las unidades del MDC, y descubre fuentes, activos y variables desde las etiquetas de InfluxDB. Actualizan cada 10 s.

**Archivos:** `provisioning/datasources/influxdb.yaml` y, en `provisioning/dashboards/`, `tableros.yaml`, `salud.json` y `telemetria.json`. Las tres capturas finales del tablero de salud están en `capturas/`.

**Cómo se carga:** el servicio `grafana` de `docker-compose.yml` monta `provisioning/` en solo lectura y carga los tableros al arrancar, sin edición desde la interfaz ni volumen propio. Con el entorno levantado (`docker compose up -d --build --wait`), se abre en http://127.0.0.1:3000 (usuario `admin`).

**Cómo se verifica:** las verificaciones 14 a 19 del registro: carga, paneles con datos, inactivo frente a reinicio, persistencia pausada, corte de InfluxDB y una fuente nueva sin cambiar el tablero. La presentación final, en «Cómo se comprobó la presentación (19/11/2026)» y «Precisiones de significado (20/11/2026)».

**Límites conocidos:**
- Sirve para ver, no para medir: no acredita el vaciado de un stream ni la integridad del conjunto. Durante un corte de InfluxDB no muestra datos nuevos.
- Series con el mismo valor se superponen, y un reinicio justo al comienzo del rango no se marca.
- Con el tablero abierto, Grafana consulta InfluxDB cada 10 s: la medición base de A13 se hace con el tablero cerrado.

## Registro de verificación

Lo que sigue es el registro de la construcción y las verificaciones de los tableros, con las fechas y los resultados de cada corrida.

### A10, paso 3. Tableros de Grafana

Dos tableros, cargados desde archivos al arrancar Grafana. El de salud del pipeline muestra lo que pide el Alcance: "la latencia de ingesta, el estado de actividad de los nodos y las tasas de error de procesamiento" (Sección VIII.A; A4, 4.8; A6, 6.5). El de telemetría muestra las variables de proceso normalizadas, con los nombres y las unidades del MDC (A5, 5.5). Grafana lee de InfluxDB y queda fuera del camino del dato (A4, 4.3). Los tableros no agregan métricas: usan solo las que publican los cuatro componentes desde el paso 2 (`cmd/persistencia/README.md`, "Métricas (paso 2)").

#### Qué se decidió

**Archivos:** los tableros son `provisioning/dashboards/salud.json` y `telemetria.json`, y no se pueden editar desde la interfaz. Grafana no tiene volumen: cada vez que se recrea el contenedor vuelve a leer los archivos, y el usuario y la contraseña vuelven a ser los iniciales (`admin`). El tablero de salud es la página de inicio. Actualizan cada 10 s, el mismo período en que se publican las métricas.

**Estado de los nodos (A4, 4.8):** tres indicadores que se leen distinto. Los de la fila "Estado ahora" se refieren siempre al presente: sus consultas usan el instante actual de InfluxDB (`now()`) y no el rango elegido, así que valen igual si se abre el tablero sobre un corte de hace una hora. El historial de escritura, en su propia fila debajo ("Historial de escritura"), sí sigue el rango elegido.

| Indicador | De dónde sale | Qué dice |
|---|---|---|
| Consulta a InfluxDB | Una consulta mínima (`SHOW DATABASES`) | Si Grafana pudo consultar la base. Si falla, todo el tablero queda sin observación: la base no deja ver nada, y eso no dice que los componentes se detuvieron |
| Escritura en InfluxDB · telemetría · último minuto y Escritura en InfluxDB · métricas · último minuto | Diferencia entre muestras consecutivas de la persistencia dentro del último minuto, un panel por stream (nunca sumados): `escrituras_fallidas` (fallos comunes), `rechazos_influx` (rechazos parciales), `rechazos_genericos` y `escrituras_204` (en el panel, "Escrituras exitosas (204)") | Cada cifra suma los incrementos observados entre las muestras disponibles del último minuto. Se usa el cambio y no el acumulado, que dejaría la base en rojo para siempre después de su primera caída. Un cero en fallos comunes se lee "sin fallos comunes nuevos observados". Con menos de dos muestras en el minuto: "sin dato suficiente". Un fallo y un 204 dentro del mismo minuto no dicen cuál fue primero |
| NATS observado | Hora de toma de la última muestra de `/varz` guardada en InfluxDB (su timestamp, no la hora de llegada a la base) | Hace cuánto se observó NATS. La muestra la toma la persistencia: si la persistencia no publica, envejece aunque NATS funcione |

Con eso se distinguen tres situaciones: la base no deja observar (triángulos rojos y "sin observación"), la base responde pero faltan avisos ("Sin aviso en los últimos 30 s"), y hubo un fallo de escritura y la escritura se reanudó. Esto último se afirma con el historial de escritura: barras de fallos en unos tramos y, en un tramo posterior, escrituras 204 de `telemetria` que aumentan. Una consulta que responde con una muestra reciente dice que se puede observar. Lo que acredita cada evidencia después de un corte:

- **Reanudación de la escritura:** el historial de escritura, con 204 de telemetría que aumentan en un tramo posterior al de los fallos. Las barras cuentan peticiones a InfluxDB fallidas o rechazadas (un lote por petición), no eventos: su altura sigue el ritmo de reintentos, no lo que falta escribir. La acumulación se ve en "Buffers y NATS". Un cero es un valor válido: el contador no cambió entre las dos muestras.
- **Stream vaciado:** Grafana puede mostrar el cero observado en una muestra de `/jsz`, que la persistencia toma cada 10 s. Para decir que `TELEMETRIA` estaba vacío en una toma se usa solo `jetstream_stream.mensajes` en 0: `pendientes` en 0 puede convivir con mensajes entregados sin confirmar (en el corte del ensayo hubo 4660 pendientes y 500 sin confirmar). Si se cita el consumidor, hacen falta `pendientes` y `sin_confirmar` en 0. Son tres observaciones distintas: stream vacío (`mensajes` en 0), consumidor sin pendientes (`pendientes` y `sin_confirmar` en 0) y secuencia objetivo alcanzada, que la acredita el piso de confirmación de A12 (`scripts/hitos-corte.ps1`), no el tablero. Un cero dice que en esa toma no quedaba nada; el vaciado ocurrió entre la toma anterior y esa, sin instante exacto. Como la muestra se guarda en InfluxDB, mientras la base está caída Grafana no la muestra: las tomas del corte aparecen después del restablecimiento, en su instante original.
- **Estado durante el corte:** un sondeo externo de `/jsz` (`scripts/observar-streams.ps1`, `scripts/hitos-corte.ps1`) registra el stream con InfluxDB caída, porque no depende de la base. Cada lectura es el estado a su hora: ningún sondeo da el instante exacto del vaciado, que cae entre dos lecturas.
- **Integridad del conjunto:** la comprueban solo las identidades en InfluxDB (fuente, activo, variable y timestamp) con valor, unidad y timestamp correctos. Un stream en cero no la acredita: `Term` también retira mensajes, y lo que el núcleo rechazó con 503 nunca entró al stream.

**Qué muestra Grafana 12.1.1 cuando la consulta falla (verificación 18):** cada panel lleva un triángulo rojo en el título, y al pasar el mouse se ve el error (con InfluxDB detenido: `dial tcp: lookup influxdb on 127.0.0.11:53: no such host`). Además, cada panel muestra su texto de "sin valor": "sin observación" en "Consulta a InfluxDB", "sin dato suficiente" en los de escritura, "sin dato" en "NATS observado" y "No data" en tablas y gráficos. Esos textos también aparecen cuando la consulta responde vacía, así que lo que distingue la falla de la base es el triángulo rojo y "sin observación".

**Actividad observada:** la tabla "Actividad observada" lista los componentes vistos en las últimas 24 h, con la hora de su última muestra (contada desde ahora) y el arranque de su proceso. Un componente figura con "Aviso reciente" si hay en InfluxDB al menos una muestra suya tomada en los últimos 30 s (tres períodos de publicación), y con "Sin aviso en los últimos 30 s" si no. La consulta usa el timestamp guardado, que es la hora en que el componente tomó la muestra, no la hora en que llegó a InfluxDB: cuenta toda muestra guardada cuya hora de toma caiga en los últimos 30 s, aunque haya llegado tarde; después de un corte de la base, las muestras atrasadas se escriben en su instante original y las que se tomaron hace más de 30 s no cuentan. La segunda etiqueta dice lo que el tablero pudo observar, no que el componente se detuvo: un adaptador puede seguir adquiriendo aunque sus avisos todavía no sean visibles en InfluxDB (por ejemplo, con la persistencia detenida). Si la consulta falla, la tabla muestra "sin observación" y el triángulo rojo. El arranque va al final, en hora local con formato corto (`DD/MM HH:mm:ss`). Las dos consultas usan `now()` de InfluxDB, no el rango del tablero: una trae el inventario de 24 h y la otra cuenta las muestras de cada componente desde `now() - 30s`. Esa cuenta se une con un cero por cada componente del inventario, así nunca vuelve vacía (si nadie publica, por ejemplo con la persistencia detenida, todos quedan en 0, sin aviso, en lugar de desaparecer la columna). El estado sale de esa cuenta, que no puede ser negativa. Grafana une las dos tablas por componente. InfluxDB 1.13 conserva solo los campos de la primera subconsulta cuando une varias en `FROM`, por eso las dos subconsultas de la cuenta tienen el mismo campo. Un componente que nunca publicó, o que lleva más de 24 h sin hacerlo, no aparece.

**Franja de actividad:** cuenta las muestras de cada componente guardadas en InfluxDB en intervalos de 10 s del reloj, ubicadas por su hora de toma. Durante un corte de la base las muestras esperan en JetStream, y la franja puede mostrar tres estados, según cuándo se la mire: mientras la base no responde, la consulta falla y no hay observación (triángulo rojo y "No data", verificación 18); si la base ya responde pero las muestras atrasadas todavía no se escribieron, esos intervalos se ven grises; cuando se escriben, aparecen en su hora de toma y el intervalo pasa a verde. No siempre se ven los tres: si el tablero refresca después de que se escribió el atraso, el gris no llega a aparecer. Por eso, en un rango histórico, los intervalos cuyas muestras se escribieron después del corte no quedan grises ni dejan una separación grande; un intervalo que perdió sus muestras (por ejemplo, si el stream de métricas se llenó, como puede pasar en una saturación de A12) sigue gris. El corte se ve en el historial de escritura si se guardaron las muestras de contadores de la persistencia; si se perdieron tomas, la diferencia siguiente conserva el total de fallos, pero no los ubica en su intervalo original. Un intervalo vacío (gris) significa "sin muestra en este intervalo", no una ausencia de avisos: dos avisos separados por poco más de 10 s pueden dejar un intervalo vacío, y el intervalo en curso puede estar vacío todavía. "Sin aviso en los últimos 30 s" queda reservado para una ausencia de más de 30 s que sigue abierta, y se ve en la tabla. Si el rango incluye una toma guardada antes del hueco y otra después, "Separación entre muestras" (tiempo entre cada muestra y la anterior, con una línea roja en 30 s) muestra un punto sobre la línea roja cuando entre esas dos tomas pasan más de 30 s.

**Reinicios:** una anotación marca cada cambio del campo `arranque` de un componente. Aparece en la primera muestra observada del proceso nuevo y dice qué componente fue. Se marca aunque se haya perdido la última muestra del proceso anterior. La serie `stream=metricas` de la persistencia no se mira, para no marcarla dos veces. El tramo de tasa que cruza el cambio va desde la última muestra del proceso anterior hasta la marca, y no se interpreta. Si el contador nuevo es menor que el viejo, la tasa da negativa y `non_negative_derivative` la descarta. Pero si se pierde la muestra de arranque del proceso nuevo (con los contadores en 0), por ejemplo porque NATS no estaba disponible, la primera muestra recibida puede traer un total mayor que el último del proceso anterior, y la tasa de ese tramo sale positiva y falsa. El tablero la conserva y la descripción de cada panel de tasas dice que no se interpreta. Límite: un reinicio justo al comienzo del rango visible no se marca, porque no hay una muestra anterior con qué comparar.

**Tasas:** contadores acumulativos con `non_negative_derivative(campo, 1s)`, por serie, entre muestras consecutivas. Son errores (o eventos) por segundo, no proporciones. Un 422 se cuenta en `rechazadas` del núcleo y en `rechazadas` del adaptador: los paneles no los suman. `pendientes` de los adaptadores es un valor instantáneo y se grafica tal cual.

**NATS (de /varz):** "Memoria" y "Conexiones actuales" son valores del instante de la toma. "Desconexiones por lentitud · acumuladas" es `slow_consumers` de NATS: el total desde el arranque del servidor NATS (nats-server 2.12.15), que no baja cuando el problema pasa y vuelve a cero solo si NATS se reinicia. Un escalón indica desconexiones nuevas entre dos tomas; un valor constante distinto de cero no dice que haya consumidores lentos ahora.

**Latencia:** cada punto es la mediana, el p95 o el máximo de una ventana de 10 s de la persistencia, sin agregar, porque los percentiles de ventanas distintas no se combinan. Una ventana sin observaciones no trae percentiles, y la serie queda cortada: la línea se corta cuando dos puntos consecutivos están a más de 15 s (la cadencia es de 10 s), así que una sola toma faltante ya se ve como hueco, nunca como cero. Un hueco indica que no hay un valor de latencia disponible para ese tramo: puede faltar el resumen de la ventana aunque se hayan procesado eventos (por ejemplo, si no se publicó esa muestra de métricas). Escala logarítmica, porque después de un corte la latencia pasa de décimas de segundo a minutos. Esa escala solo dibuja valores positivos: si el reloj de la fuente está adelantado, la diferencia puede resultar negativa aunque la medición se haya procesado (la persistencia la incluye en el resumen; `cmd/persistencia/latencia.go`), y ese valor no se ve en el gráfico.

**Telemetría:** las listas de fuente, activo y variable se leen de las etiquetas de InfluxDB, encadenadas (los activos de las fuentes elegidas y las variables de esos activos). Hay un panel por variable, con una serie por fuente y activo y la unidad en la leyenda. Cada punto es el último valor de su intervalo de dibujo, no un promedio, para no inventar valores en estados discretos (`en_marcha` no vale 0,4), y la línea es escalonada: se mantiene hasta el punto siguiente, así `en_marcha` pasa de 0 a 1 sin valores intermedios. El intervalo de dibujo crece con el rango, con 2 s como mínimo porque las fuentes publican una vez por segundo. Un intervalo sin datos queda vacío (`fill(null)`) y corta la línea: un intervalo de dibujo sin muestras se ve como hueco, y una señal continua no aparenta interrupciones. Al ampliar el rango, una ausencia corta puede compartir intervalo con una lectura válida y no verse. Por la misma razón, un intervalo puede ocultar una parada breve, un pico o una transición si el valor volvió a cambiar antes de su última muestra; es más probable en rangos amplios, y para verlos hay que acotar el rango. Una fuente nueva aparece sin cambiar el archivo (A4, 4.4).

**Presentación (versión final, 19/11/2026, cierre de A10):** el tablero se lee sin abrir las descripciones ni usar el mouse.

- **Presente frente a rango:** el título de cada fila lo dice. La primera es "Estado actual · independiente del rango elegido" (cada indicador explica su propia ventana: último minuto o últimos 30 s); las demás terminan en "· rango elegido". Con un rango histórico absoluto, la tabla puede decir "Aviso reciente" mientras los gráficos muestran un corte viejo.
- **Distribución:** probada a 1920 px con zoom 100 % (modo kiosco) y a 1536 px CSS, el ancho real de la estación (pantalla de 1920 × 1080 con Windows al 125 %), con el menú lateral de Grafana fijo, que deja unos 1220 px para el tablero. En "Estado ahora", las tarjetas de escritura van en una línea propia debajo de la tabla; la persistencia tiene su propia línea en los errores, y los consumidores tienen espacio para las seis filas de su leyenda.
- **Notas visibles:** tres paneles de texto, sin consulta, explican lo que antes solo estaba en las descripciones: cómo leer el historial (incremento entre muestras, qué es una escritura exitosa y qué suman las tarjetas), que las tasas de "Progreso del dato" no se suman ni son porcentaje persistido (y que las dos series de la persistencia suman cada evento o muestra después del 204 de InfluxDB y del envío exitoso de su ack a JetStream: `escrituras_204` se cuenta antes de enviar los acks y un ack fallido no suma en `escritos`, `cmd/persistencia/lote.go`; por eso una escritura exitosa del historial puede incluir un evento que todavía no sumó en progreso), y qué son las columnas "Last \*" y "Max" de las leyendas. Grafana muestra su interfaz en inglés aunque el navegador esté en castellano: los encabezados de esas columnas no se pueden traducir desde el JSON.
- **Leyendas con valores:** "Last \*" es el último valor disponible en el rango (puede ser anterior a un hueco) y aparece en Progreso del dato, Latencia, Pendientes, Ocupación, Mensajes, Consumidores, NATS y Telemetría. "Max" es el máximo de la serie visible: en Latencia, en una fila p95, el mayor p95 de las ventanas mostradas; en los errores, la tasa máxima del rango, así un fallo se atribuye a su serie sin el mouse. En Ocupación, un stream vacío no se dibuja en la escala logarítmica pero su "0 B" se lee en la leyenda; una consulta sin datos deja la leyenda vacía y "No data", que no es un cero.
- **Color, trazo y posición:** el color tiene el mismo significado en todo el tablero de salud (Modbus y su adaptador en azul, MQTT en naranja, el núcleo en violeta, la persistencia y el stream de telemetría en verde azulado, el stream de métricas en amarillo). Donde dos series pueden coincidir, también cambia el trazo o la posición: en el historial y en los errores de la persistencia, barras de telemetría en color pleno a la izquierda del instante y de métricas en tono claro a la derecha; en Progreso del dato, los adaptadores y el núcleo con trazo grueso y el adaptador MQTT y la persistencia con rayas encima; percentiles con trazo continuo, rayas y puntos. Las leyendas dicen la instancia, la etapa y lo que cuenta ("nucleo · eventos de telemetría publicados/s", "persistencia · muestras de métricas escritas/s (otro flujo)").
- **Unidades visibles:** errores en "errores por segundo" (en el historial, en cambio, incrementos entre muestras); lecturas pendientes como "cantidad instantánea"; ocupación en bytes con escala logarítmica; NATS con "memoria de NATS" en el eje derecho y "cantidad" (conexiones actuales y desconexiones por lentitud acumuladas) en el izquierdo. Los paneles de errores arrancan en una escala de 0 a 0,5 por segundo, así un fallo aislado (unos 0,1 por segundo) se distingue de cero.
- **Franja de 10 s:** la leyenda dice qué es cada color: verde, al menos una muestra en el intervalo; gris, no se registró una muestra en ese intervalo de reloj, que no es inactividad (el umbral es 30 s).
- Los colores fijos nombran solo a las dos fuentes y los cuatro componentes actuales: una fuente nueva aparece con un color automático, sin cambiar las consultas. En Grafana, una expresión de renombre o de selección escrita sin barras se compara contra el nombre entero; por eso van entre barras (`/…/`).

**Telemetría (presentación final):** un panel por variable a todo el ancho, uno debajo del otro, con la leyenda abajo y el último valor de cada serie. Con las 20 series de temperatura la leyenda ocupa cuatro renglones y el gráfico se puede explorar; con dos activos se identifican las dos curvas por nombre, fuente, unidad y valor (y así por su posición, además del color). El eje dice "valor en la unidad de la leyenda", porque la unidad sale de la etiqueta de cada serie. La tabla "Últimos valores del rango" ordena las columnas activo, variable, valor, unidad, fuente e "instante (hora local)" con milisegundos: con un rango histórico se ve cuándo se midió el valor mostrado, y un 0 se lee como dato (`en_marcha` detenido).

**Enlace de defensa** (temperatura de `compresor-1` y `equipo-1`, últimos 15 minutos; los filtros van en la URL y el tablero sigue descubriendo fuentes, activos y variables desde los datos):

```
http://127.0.0.1:3000/d/telemetria/telemetria?orgId=1&var-fuente=$__all&var-activo=compresor-1&var-activo=equipo-1&var-variable=temperatura&from=now-15m&to=now
```

**Límites que siguen:** en la vista general, series con el mismo valor se superponen (las diez de `en_marcha` suelen valer 1 a la vez): se separan filtrando activos o se leen en la tabla. Una marca de reinicio dice qué componente fue solo al pasar el mouse; sin el mouse se ve la línea y el cambio de "arranque del proceso" en la tabla. "adaptador-mqtt-01 · consultas fallidas" está oculta en el panel de adaptadores, porque ese adaptador no tiene ese contador y la serie venía vacía; es la única serie oculta por nombre, y si una fuente nueva sin ese contador apareciera, mostraría "Max" vacío (serie sin datos, no un cero). Los textos relativos ("a few seconds ago") y los encabezados de las leyendas los pone Grafana en inglés.

**Cómo se comprobó la presentación (19/11/2026):** en `ensayo-a10-p3`, con su corte conservado (02:40:36 a 02:42:08) y en operación normal, con acceso anónimo solo en el ensayo (archivo Compose adicional fuera del repositorio) y Chrome sin ventana a 1920 px (escala 1) y a 1536 px (escala 1,25). No se provocaron fallas nuevas. Las consultas, las anotaciones y las variables quedaron iguales a la versión commiteada: comparadas por script panel por panel, y en `git diff` cada línea de consulta que aparece sale y vuelve a entrar idéntica (cambio de posición).

- **Operación normal:** se leen los cuatro componentes con "Aviso reciente", 30 lecturas/s por adaptador, unos 60 eventos de telemetría/s publicados y escritos, 1,2 muestras de métricas/s, y los streams en 0 B frente a 64 y 16 MiB.
- **Pausa, reinicio y falla de consulta:** con el rango de 02:35 a 02:40 se ven la pausa de MQTT de la verificación 16 (gris en la franja y un punto de 1,33 min en la separación) y la marca del reinicio del núcleo de las 02:38:14, mientras la tabla dice "Aviso reciente" porque describe el presente. "Sin aviso en los últimos 30 s" se vio con MQTT pausado 45 s (20:17:11 a 20:17:56). La falla de consulta es la de la verificación 18 (triángulo rojo y "sin observación"), sin repetirla.
- **Corte y recuperación:** las barras de fallos de telemetría ocupan los intervalos que terminan entre las 02:40:41 y las 02:42:11. El primer intervalo con 204 de telemetría después de los fallos termina a las 02:42:11,3 y tiene 1 fallo y 28 escrituras exitosas, sin orden determinable dentro del intervalo. El siguiente termina a las 02:42:21,3, con 35 escrituras exitosas y ningún fallo. En los buffers, "Mensajes en los streams" sube hasta unos 5.100 mensajes de telemetría y una toma posterior al restablecimiento lo muestra en 0, "Consumidores" muestra los 500 entregados sin confirmar durante el corte, y "Progreso del dato" muestra al núcleo publicando mientras la persistencia escribe 0 y después el pico de drenaje (unos 550 eventos/s).
- **Telemetría:** el enlace muestra las dos temperaturas en °C; con el rango de 20:29:44 a 20:34:44 la tabla muestra `en_marcha` en 0 para `compresor-1` a las 20:34:43.557.

**Precisiones de significado (20/11/2026):** solo textos y rótulos; las consultas, los contadores y la configuración quedaron iguales (comparadas por script). NATS con "Conexiones actuales" y "Desconexiones por lentitud · acumuladas"; hora de toma en la franja, la separación, la actividad y NATS observado; aviso de `last(valor)` en telemetría; tarjetas "Escritura en InfluxDB · telemetría · último minuto" y "Escritura en InfluxDB · métricas · último minuto"; barras del historial como peticiones fallidas o rechazadas. La nota del historial pasó a cuatro filas, porque a 1536 px CSS no entraba, y los paneles siguientes bajaron una fila. En la validación final (20/11/2026, contra InfluxDB y Grafana en operación normal, en el reinicio del principal y en el corte de `ensayo-a10-p3`) se agregaron cuatro aclaraciones, sin cambiar consultas: en "Progreso del dato", que la muestra de cierre puede quedar a pocos milisegundos de la periódica y dar 0/s (52 ms en el caso observado); en "Lecturas pendientes", que un 30 aislado en Modbus es la consulta en tránsito y que la contrapresión se reconoce en varias tomas seguidas; en "Consumidores", la leyenda "Reentregados aún sin confirmar" (`num_redelivered` es instantáneo y ya está incluido en los entregados sin confirmar: 4660 + 500 = 5160 en la toma de las 02:42:01); y en "Mensajes", "Consumidores" y "Ocupación", que la línea entre dos tomas no mide el vaciado (310 mensajes a las 02:42:11 y la primera toma en cero a las 02:42:21). La nota de progreso pasó a cinco filas y los paneles siguientes bajaron una fila. Después de estas aclaraciones se rehicieron las tres capturas de salud, que están en `capturas/`: `final-salud-normal.png`, en operación normal con el rango del 20/11 de 01:13:00 a 01:16:00 (operación estable, sin reinicios ni errores), a 1920 px en modo kiosco; `final-salud-normal-1536.png`, el mismo escenario y el mismo rango a 1536 px CSS, con el menú lateral de Grafana fijo; y `final-salud-pausa-y-reinicio.png`, con el rango del 19/11 de 02:35:00 a 02:40:00 de `ensayo-a10-p3` (pausa de MQTT con una separación de 77,5 s y reinicio del núcleo a las 02:38:14,9), con ese ensayo levantado solo con InfluxDB y Grafana, por eso su fila de estado actual dice "Sin aviso en los últimos 30 s" y "sin dato suficiente". Se cierra con eso la actualización de capturas de A10. Revisión externa sobre la validación final (20/11/2026, aceptada entera, solo textos): el stream vacío se afirma solo con `mensajes` en 0 (el consumidor sin pendientes pide `pendientes` y `sin_confirmar` en 0, y la secuencia objetivo la acredita A12); la franja durante un corte pasa por sin observación, gris y verde; en los errores de la persistencia, sin barra solo hay un cero si hay dos muestras comparables; las tarjetas y el historial avisan que `non_negative_difference` no separa procesos por `arranque`; "Actividad observada" cuenta toda muestra tomada en los últimos 30 s aunque llegue tarde; y pendientes remite a `leidas` y `enviadas` de `contadores`. Consultas, anotaciones y variables iguales a `HEAD` (comparadas por script en los dos tableros), JSON válido y cargado por Grafana. Las capturas no se rehicieron: estos cambios están en descripciones que no se ven en ellas. Segunda revisión externa (20/11/2026, solo textos, consultas iguales a `HEAD` por panel y `refId`): Progreso sí grafica `leidas` (falta `enviadas`), la barra en una marca de reinicio no es una tasa interpretable, y la franja y la separación quedan grises solo si el intervalo perdió sus muestras (el gris intermedio puede no verse). Tercera revisión: la separación de un hueco se observa solo si el rango incluye una toma guardada a cada lado y supera la línea roja solo con más de 30 s entre ambas (sin puntos sobre el umbral no se acredita que se conservó cada muestra), y el corte se ve en el historial solo si se guardaron las muestras de contadores de la persistencia. La frase final de la franja (panel y README) quedó con la misma condición. Rótulos y textos comprobados en localhost a 1536 px CSS, sin cortes.

Las verificaciones 14 a 19 de abajo usan los nombres anteriores a esta pasada ("Componentes", "activo", "inactivo", "Escritura por stream").

**El tablero sirve para ver, no para medir:** las mediciones de la Fase IV salen de consultas propias a InfluxDB. Con el tablero abierto, Grafana consulta InfluxDB cada 10 s, e InfluxDB está dentro del presupuesto del middleware: la medición base de A13 se hace con el tablero cerrado (decisión experimental propia), y cada corrida registra si había un navegador refrescándolo.

#### Paneles del tablero de salud

| Fila | Panel | Medición y campos |
|---|---|---|
| Estado actual | Consulta a InfluxDB, NATS observado, Escritura en InfluxDB · telemetría · último minuto, Escritura en InfluxDB · métricas · último minuto, Actividad observada | `contadores` (`arranque`, `escrituras_fallidas`, `rechazos_influx`, `rechazos_genericos`, `escrituras_204`), `nats` |
| Historial de escritura | Nota de lectura e Historial de escritura por stream (ancho completo) | `contadores` (`escrituras_fallidas`, `rechazos_influx`, `rechazos_genericos`, `escrituras_204`) |
| Actividad y progreso | Muestras por intervalo de 10 s de reloj, Separación entre muestras, Progreso del dato por etapa | `contadores` (`arranque`; `leidas`, `publicadas`, `escritos`) |
| Latencia de ingesta | Latencia de ingesta por fuente · p50, p95 y máximo por ventana de 10 s | `latencia` (`p50_ns`, `p95_ns`, `max_ns`) |
| Errores de procesamiento | Núcleo, Adaptadores y Persistencia, en errores por segundo (la persistencia por stream, en su propia línea) | `contadores` (los contadores de rechazo, descarte y fallo de cada componente) |
| Buffers y NATS | Lecturas pendientes (cantidad instantánea), Ocupación de los streams, Mensajes en los streams, Consumidores · mensajes por situación, NATS (de /varz) | `contadores` (`pendientes`), `jetstream_stream`, `jetstream_consumidor`, `nats` |

Cada panel tiene una descripción (el ícono "i" junto al título) que dice cómo leerlo.

#### Archivos

| Archivo | Contenido |
|---|---|
| `provisioning/datasources/influxdb.yaml` | Origen de datos InfluxDB, base `middleware` (A7) |
| `provisioning/dashboards/tableros.yaml` | Carga de los tableros desde esta carpeta, sin edición desde la interfaz |
| `provisioning/dashboards/salud.json` | Tablero de salud del pipeline (`uid` `salud-pipeline`) |
| `provisioning/dashboards/telemetria.json` | Tablero de telemetría (`uid` `telemetria`) |

En `docker-compose.yml`, `GF_DASHBOARDS_DEFAULT_HOME_DASHBOARD_PATH` hace del tablero de salud la página de inicio. Los límites y el puerto no cambian.

#### Cómo se ve funcionando

Con el entorno levantado, abrir http://127.0.0.1:3000 (usuario y contraseña `admin`; Grafana pide cambiarla, se puede omitir). La página de inicio es el tablero de salud. El de telemetría está en Dashboards. Durante un corte de InfluxDB, el tablero no muestra datos nuevos: triángulos rojos y "sin observación". Lo que pasa mientras tanto se ve afuera de InfluxDB, en `/jsz` (http://127.0.0.1:8222/jsz?streams=true), con los streams creciendo. Al volver la base, las muestras del corte aparecen en su hora original (pedido 4 de Román).

#### Cómo se verifica

Se corren en otro proyecto de ensayo, `ensayo-a10-p3`, con volúmenes propios, bajando antes el entorno principal. Dos corridas el 19/11/2026, horas de la estación (-03:00). La primera (de 01:51 a 02:02) se corrió con equivalentes de `curl` desde Git Bash. La segunda (de 02:35 a 02:44), después de la revisión externa, repitió las verificaciones afectadas por los cambios de paneles: los comandos de las verificaciones 14, 18 y 19 y la consulta de escritura de la 15 se corrieron tal como están abajo, en Windows PowerShell 5.1; los demás son la transcripción a PowerShell de lo corrido con `curl`. Lo que se ve en el tablero se comprobó en el navegador.

Windows PowerShell 5.1 muestra `°C` como `Â°C` en las respuestas de InfluxDB: decodifica mal la respuesta, que llega en UTF-8 con `charset=utf-8`. Lo guardado es correcto (con `curl`, los bytes son `C2 B0 43`).

```powershell
docker compose stop
```

```powershell
docker compose -p ensayo-a10-p3 up -d --build --wait
```

```powershell
function Q($q) { (Invoke-RestMethod ("http://127.0.0.1:8086/query?db=middleware&epoch=ns&q=" + [uri]::EscapeDataString($q))).results[0].series }
$G = @{ Authorization = "Basic " + [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes("admin:admin")) }
```

**14. Los tableros cargan.**

```powershell
(Invoke-RestMethod "http://127.0.0.1:3000/api/search?type=dash-db" -Headers $G) | Select-Object uid, title
(Invoke-RestMethod "http://127.0.0.1:3000/api/datasources/uid/influxdb/health" -Headers $G).message
(docker compose -p ensayo-a10-p3 logs grafana | Select-String "provisioning.dashboard" | Select-String "level=error").Count
(Invoke-RestMethod "http://127.0.0.1:3000/api/dashboards/home" -Headers $G).dashboard.title
```

(Los dos tableros, `salud-pipeline` y `telemetria`; el origen de datos responde, "6 measurements found"; 0 errores de carga de tableros en el log; la página de inicio es "Salud del pipeline".)

**15. Los paneles tienen datos.** Las consultas de los paneles, corridas directo contra InfluxDB:

```powershell
Q "SELECT last(arranque) / 1000000 AS arranque FROM contadores WHERE time > now() - 24h AND stream <> 'metricas' GROUP BY componente" | ForEach-Object { "$($_.tags.componente): $($_.values[0] -join ',')" }
Q "SELECT sum(f) AS fallos_comunes, sum(e) AS escrituras_204 FROM (SELECT non_negative_difference(escrituras_fallidas) AS f, non_negative_difference(escrituras_204) AS e FROM contadores WHERE componente = 'persistencia' AND time > now() - 1m GROUP BY stream) GROUP BY stream" | ForEach-Object { "$($_.tags.stream): $($_.values[0][1..2] -join ',')" }
Q "SELECT p50_ns, p95_ns, max_ns FROM latencia WHERE time > now() - 5m GROUP BY fuente" | ForEach-Object { "$($_.tags.fuente): $($_.values[-1] -join ',')" }
Q "SELECT bytes, max_bytes, mensajes FROM jetstream_stream WHERE time > now() - 5m GROUP BY stream" | ForEach-Object { "$($_.tags.stream): $($_.values[-1] -join ',')" }
Q "SHOW TAG VALUES FROM telemetria WITH KEY = variable" | ForEach-Object { $_.values | ForEach-Object { $_[1] } }
```

(Los cuatro componentes con su `arranque`; 0 fallos de escritura en el último minuto (segunda corrida, por stream: `metricas` 0 fallos y 20 escrituras 204, `telemetria` 0 y 166); latencia de las dos fuentes con p50 de 83 a 95 ms; los dos streams vacíos, con `max_bytes` 268435456 y 16777216; cinco variables: `en_marcha`, `energia`, `presion`, `temperatura` y `velocidad`. En el navegador, todos los paneles con datos, y en el de temperatura, las dos fuentes en el mismo panel, con el mismo nombre y la misma unidad.)

**16. Inactivo frente a reinicio.** Se pausa el adaptador MQTT 40 s, se lo reanuda y se reinicia el núcleo:

```powershell
docker compose -p ensayo-a10-p3 pause adaptador-mqtt
Start-Sleep 40
```

(En el tablero: la fila `adaptador-mqtt-01` sigue en la tabla y pasa a inactiva, con "2 minutes ago"; las otras tres siguen activas.)

```powershell
docker compose -p ensayo-a10-p3 unpause adaptador-mqtt
Start-Sleep 25
docker compose -p ensayo-a10-p3 restart nucleo
Start-Sleep 30
Q "SELECT elapsed(arranque, 1ms) FROM contadores WHERE componente='adaptador-mqtt-01' AND time > now() - 3m" | ForEach-Object { $_.values | ForEach-Object { $_ -join ',' } }
Q "SELECT arranque, publicadas FROM contadores WHERE componente='nucleo' AND time > now() - 70s" | ForEach-Object { $_.values | ForEach-Object { $_ -join ',' } }
```

(Primera corrida. Pausa de 01:51:55 a 01:53:39. La primera muestra después de la pausa, a las 01:53:39,26, está a 106,3 s de la anterior y trae el mismo `arranque`: el tablero la muestra como ausencia y no marca reinicio. El núcleo se reinició a las 01:54:04,7. Sus muestras: 01:54:03,42 con `publicadas` 8820; 01:54:05,57 con 8940 y el mismo `arranque` (la muestra del cierre ordenado); 01:54:06,81 con otro `arranque` (`1795064046806900690`) y 0; 01:54:16,81 con 687. En el tablero, la marca "nucleo" está a las 01:54:06, en la primera muestra del proceso nuevo, y la columna "arranque del proceso" de la tabla pasó a 01:54:06. El tramo que cruza el cambio va de 01:54:05,57 a 01:54:06,81: de 8940 a 0, una tasa negativa que `non_negative_derivative` descarta. En esta corrida no hubo tasa positiva falsa, porque la muestra de arranque del proceso nuevo llegó; aparece solo si esa muestra se pierde, como se explica en "Reinicios".)

(Segunda corrida, con la tabla calculada contra el presente y el tablero abierto con un rango histórico absoluto, el del corte de la primera corrida, de 01:56:30 a 02:01:00. Con MQTT activo, la fila `adaptador-mqtt-01` aparece activa, con "a few seconds ago". Con MQTT pausado de 02:36:32 a 02:37:48, a los 40 s, la misma fila con el mismo rango pasa a inactiva, con "a minute ago", aunque en ese rango MQTT publicaba. El núcleo se reinició a las 02:38:13,3: la muestra del cierre ordenado, a las 02:38:13,98, tiene `publicadas` 9960; la primera del proceso nuevo, a las 02:38:14,92, otro `arranque` (`1795066694922814989`) y 0; la siguiente, a las 02:38:24,93, 633. La marca "nucleo" quedó a las 02:38:14.)

(Latencia con una toma faltante, segunda corrida: con MQTT pausado de 02:38:52 a 02:39:13, la persistencia no publicó la ventana de `mqtt-01` de las 02:39:11. Sus puntos quedaron a las 02:39:01 y 02:39:21, a 20 s, y el panel corta la línea entre los dos.)

**17. Persistencia pausada.** Si la persistencia no escribe, ninguna métrica llega a InfluxDB:

```powershell
docker compose -p ensayo-a10-p3 pause persistencia
Start-Sleep 45
Invoke-RestMethod "http://127.0.0.1:8222/varz" | Select-Object now, connections
docker compose -p ensayo-a10-p3 unpause persistencia
```

(Pausa de 01:55:26 a 01:56:42. En el tablero, los cuatro componentes inactivos (A6, 6.5) y "NATS observado" en "a minute ago", mientras `/varz`, consultado desde la estación a las 01:56:13, respondía con 4 conexiones: la muestra de NATS envejece aunque NATS siga funcionando.)

**18. Corte de InfluxDB de 90 s (pedido 4 de Román).** Un bucle guarda cada 5 s el estado de los dos streams desde `/jsz`, con la hora de la estación, durante el corte y después del restablecimiento. Se registran aparte el instante en que vuelve `docker compose stop`, el instante en que vuelve `docker compose start` y el del primer 204 de `/ping`, que se consulta apenas vuelve `start` y después cada 100 ms:

```powershell
function J { $j = (Invoke-RestMethod "http://127.0.0.1:8222/jsz?streams=true").account_details.stream_detail; $t = $j | Where-Object name -eq TELEMETRIA; $m = $j | Where-Object name -eq METRICAS; "$(Get-Date -Format o),$($t.state.messages),$($t.state.bytes),$($m.state.messages),$($m.state.bytes),$($m.state.last_seq)" }
J
docker compose -p ensayo-a10-p3 stop influxdb
$corte = [DateTimeOffset]::Now
$durante = foreach ($i in 1..18) { Start-Sleep 5; J }
docker compose -p ensayo-a10-p3 start influxdb
$inicio = [DateTimeOffset]::Now
while ($true) { try { $r = Invoke-WebRequest "http://127.0.0.1:8086/ping" -UseBasicParsing -TimeoutSec 1; if ($r.StatusCode -eq 204) { break } } catch { }; Start-Sleep -Milliseconds 100 }
$ping = [DateTimeOffset]::Now
$despues = foreach ($i in 1..8) { Start-Sleep 5; J }
"corte $($corte.ToString('o')); start $($inicio.ToString('o')); ping 204 $($ping.ToString('o'))"
"-- durante"; $durante
"-- después"; $despues
```

(Segunda corrida, en PowerShell: corte de 02:40:36,033 a 02:42:08,026, 92,0 s, contados entre los retornos de `stop` y `start`. El primer 204 de `/ping` llegó a las 02:42:08,381, 355 ms después del retorno de `start`. Durante el corte, `TELEMETRIA` creció unos 300 eventos cada 5 s, hasta 5490 eventos y 1.416.579 bytes, y `METRICAS` unas 10 muestras cada 10 s, hasta 92 y 27.652 bytes. Después del restablecimiento, `/jsz` mostró a las 02:42:13,4 `TELEMETRIA` con 25 mensajes y `METRICAS` con 0, y en las observaciones siguientes `TELEMETRIA` entre 0 y 30 mensajes, que es el flujo vivo de las dos fuentes.)

(Primera corrida, con `curl` desde Git Bash: corte de 01:57:57,732 a 01:59:31,338, 93,6 s. El 204 de `/ping` llegó 77 ms después del retorno de `docker compose start`: es el intervalo entre ese retorno y el 204, no el tiempo de arranque de InfluxDB. `TELEMETRIA` llegó a 5610 eventos y 1.446.944 bytes y `METRICAS` a 92 y 27.686 bytes. Que los dos streams estaban en 0 a las 01:59:36,5 es una observación de `/jsz` a esa hora, no el instante exacto del vaciado.)

(Durante el corte, el tablero mostraba en cada panel el triángulo rojo con el error `dial tcp: lookup influxdb on 127.0.0.11:53: no such host`, "sin observación" en "Consulta a InfluxDB", "sin dato suficiente" en los de escritura (segunda corrida), "sin dato" en "NATS observado" y "No data" en la tabla y los gráficos. En la primera corrida, dos indicadores todavía decían "sin muestras de la persistencia" y "sin muestras en 24 h", que no es lo que pasaba, y se cambiaron.)

Después del drenaje, las muestras del corte están en su hora original y no hay ninguna ausencia mayor que el umbral. Los límites salen de los instantes de esta ejecución: desde 30 s antes del corte hasta 30 s después del 204, para incluir al menos una muestra anterior y una posterior y comprobar los dos bordes. Se cuentan las filas reales y se calcula la separación entre timestamps consecutivos; una consulta sin puntos informa 0 filas:

```powershell
$c0 = $corte.ToUnixTimeMilliseconds() * 1000000
$c1 = $ping.ToUnixTimeMilliseconds() * 1000000
$desde = $c0 - 30000000000
$hasta = $c1 + 30000000000
foreach ($c in "adaptador-modbus-01", "adaptador-mqtt-01", "nucleo", "persistencia") {
  $s = Q "SELECT arranque FROM contadores WHERE componente='$c' AND stream <> 'metricas' AND time >= $desde AND time <= $hasta"
  $t = @(); if ($s) { $t = @($s.values | ForEach-Object { [int64]$_[0] }) }
  $sep = 0; for ($i = 1; $i -lt $t.Count; $i++) { $d = ($t[$i] - $t[$i - 1]) / 1000000; if ($d -gt $sep) { $sep = $d } }
  $antes = @($t | Where-Object { $_ -lt $c0 }).Count
  $dentro = @($t | Where-Object { $_ -ge $c0 -and $_ -le $c1 }).Count
  $luego = @($t | Where-Object { $_ -gt $c1 }).Count
  "$c filas $($t.Count) (antes $antes, durante $dentro, después $luego), separación máxima $([string][math]::Round($sep)) ms"
}
```

(Segunda corrida: 15 filas por componente, 3 antes del corte, 9 durante y 3 después, con separación máxima de 10.002, 10.001, 10.001 y 10.004 ms. Con un componente inexistente, el mismo bloque informó 0 filas y separación 0. En la primera corrida, con otra consulta, también 15 muestras por componente en 150 s y separación máxima de 10.000 ms; las del núcleo dentro del corte: 01:58:06,8 a 01:59:26,8, una cada 10 s.)

(En el tablero, con el rango del corte de la segunda corrida: la franja de actividad sin intervalos vacíos, y en "Escritura por stream", barras de fallos comunes de `telemetria` en cada tramo del corte con la línea de 204 en 0. El tramo que termina a las 02:42:11 tiene 1 fallo y 28 escrituras 204, que no dicen cuál fue primero. El de las 02:42:21 tiene 0 fallos y 35 escrituras 204: es la evidencia de que la escritura de telemetría se reanudó. Lo que acredita cada evidencia sobre el vaciado y la integridad está en "Estado de los nodos", arriba.)

**19. Una fuente nueva aparece sin cambiar el tablero.** Esta verificación prueba la extensibilidad del tablero: un punto escrito directo en InfluxDB, con una fuente que no existía, aparece con el mismo archivo. La integración completa de una fuente (adaptador, mapeo, núcleo y persistencia) la prueba A11.

```powershell
(Get-FileHash deployments\grafana\provisioning\dashboards\telemetria.json).Hash
$ns = [string]([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() * 1000000)
$linea = "telemetria,fuente=prueba-01,activo=equipo-a,variable=temperatura,unidad=°C valor=21.5 $ns"
Invoke-RestMethod -Method Post "http://127.0.0.1:8086/write?db=middleware&precision=ns" -Body ([Text.Encoding]::UTF8.GetBytes($linea))
Q "SHOW TAG VALUES FROM telemetria WITH KEY = fuente" | ForEach-Object { $_.values | ForEach-Object { $_[1] } }
(Get-FileHash deployments\grafana\provisioning\dashboards\telemetria.json).Hash
```

(Primera corrida, con `prueba-01`: escritura 204, la lista de fuentes pasó a `modbus-01`, `mqtt-01` y `prueba-01`, y en el tablero la variable "Fuente" ofrece `prueba-01` y el panel de temperatura muestra su punto, 21,5 °C, junto a las dos fuentes reales. Después de la revisión externa cambió `telemetria.json`, así que la segunda corrida repitió los comandos en PowerShell con `prueba-02`: la lista pasó a incluir `prueba-02`, y el hash SHA-256 del archivo fue el mismo antes y después, `DE3ABAD982C1359957699784A4CF972747F6EB40CBAF00ACD2C268716F419F6F`. Después de esa corrida, `telemetria.json` cambió solo en el texto de la descripción del panel ("un intervalo de dibujo sin muestras se ve como hueco"); con finales de línea LF, como lo guarda git, su hash es `205157ACBAE18AAF2E0ED2F033C557038DF41B433C55864602470368A9A5D803`. Los hashes de la verificación se calcularon sobre la copia de trabajo, que en esa corrida tenía finales CRLF: lo que comprueban es que el archivo no cambió entre antes y después de escribir el punto.)

Al terminar, `docker compose -p ensayo-a10-p3 down` detiene el ensayo y conserva sus volúmenes, y `docker compose up -d --wait` vuelve a levantar el entorno principal.
