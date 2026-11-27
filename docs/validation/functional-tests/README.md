# A11. Pruebas funcionales e integración: corridas y evidencia

README de trabajo de A11. Lo completa el paso 5 junto con el entregable (`functional-tests.md`). Las herramientas están descritas en `scripts/README.md`, sección "A11, paso 1".

## Notas de las corridas

### Escenario 1, solo Modbus (`2026-11-27_045859-escenario1-solo-modbus`)

**Pruebas de Go de la rama base:** `go-build.txt`, `go-vet.txt` y `go-test.txt` no identifican el comando, la carpeta ni la hora, y los dos primeros solo dicen "código de salida: 0". Se volvieron a correr en la carpeta principal, en `b6853d8` y con el árbol limpio, con `-p 1` porque `ensayo-a11` estaba arriba. Los archivos nuevos son `go-build-2.txt`, `go-vet-2.txt` y `go-test-2.txt`, y cada uno abre con el comando, la carpeta, `git rev-parse HEAD`, `git status --porcelain` (vacío) y la hora. Los tres terminaron con código 0. Un primer intento de esos tres archivos anotaba como código de salida el de un `echo` y no el del comando: se borró sin revisar y se generó otra vez.

**Traza Modbus (`traza-modbus/resumen.txt`):**
- **Las dos marcas de tiempo:** difieren en 0,145 ms. La captura marca el paquete en la interfaz del simulador, y el adaptador toma la hora cuando vuelve `ReadRegisters` (`cmd/adaptador-modbus/consulta.go`, líneas 42 a 54). Son dos relojes de dos puntos distintos del camino. `resumen.txt` dice que el adaptador puso el timestamp 0,145 ms después de la respuesta: se deja como está, porque es evidencia, y vale esta lectura.
- **La transacción elegida:** el registro 0 vale 65418 en las transacciones 190 a 193, así que ese control por sí solo no distingue si el script eligió otra. La 191 queda confirmada por la energía, en forma independiente. Sus registros 2 y 3 dan 1 × 65536 + 34666 = 100202, un valor único en la captura, y la lectura `holding:2` con 100202 tiene el mismo timestamp que la de `holding:0` (`1795766863848689407`).

**Captura del tablero (`tablero-antes.png`):** es la segunda toma, con la barra de variables (`Fuente` en All), el rango de 05:05:00 a 05:10:00 y el panel `temperatura`, que solo tiene series de `modbus-01` en °C. La primera mostraba solo el panel `energia`, una variable que solo tiene Modbus y que no cambia al sumar MQTT. Se reemplazó por esta.

**Primer `up --build` fallido:** el primer `docker compose -p ensayo-a11 up -d --build --wait` falló al compilar las imágenes en paralelo: BuildKit cortó la conexión con "EOF" (`compose-up.txt`). El segundo intento compiló de a una imagen (`COMPOSE_PARALLEL_LIMIT=1`) y levantó los siete servicios sanos (`compose-up-2.txt`).

**Interrupción externa al ensayo, entre los dos escenarios:**
- Después de registrar el escenario 1, los siete contenedores de `ensayo-a11` se detuvieron a la vez a las 05:20:27 (-03:00), con código 255 y sin terminación por memoria (`detencion-externa.csv`). Docker se cerró por debajo: no falló el middleware.
- Se volvieron a arrancar a las 11:42:47 con `docker compose -p ensayo-a11 start` desde la carpeta principal, sin `up`, para no recrear contenedores (`compose-start.txt`).
- Los siete conservaron el mismo contenedor y la misma imagen, con un arranque nuevo (`contenedores-despues-del-reinicio.csv` y su comparación).
- Esa foto nueva es la base de comparación del paso 3.

**Log del núcleo cortado por la caída:**
- La caída dejó 577 bytes nulos en el archivo de log del núcleo, justo antes de la primera línea del arranque nuevo. `docker logs` no puede leer más allá de ese punto: leído desde el principio se detiene ahí, y desde el final no llega a la línea del mapeo.
- La línea está intacta en el archivo crudo, leído en solo lectura desde un contenedor (`nucleo-rearranque.txt`): "14:42:59 mapeo de modbus-01: 30 entradas".
- Los logs de los demás contenedores pueden tener el mismo problema. Un script que lea un log entero con `docker logs` (por ejemplo, `hitos-corte.ps1` con el de la persistencia) tiene que tenerlo en cuenta en este proyecto.

### Para el paso 3 (revisión de Codex del paso 2)

**Comparación de contenedores:** va contra la foto tomada después del reinicio (`contenedores-despues-del-reinicio.csv`), no contra la primera. Tiene que mostrar que el núcleo, la persistencia y Grafana conservan los mismos IDs de contenedor e imagen, con un arranque nuevo solo en el núcleo y el mismo arranque en los otros dos. Que sigan siendo los mismos contenedores y la misma imagen es lo que sostiene que el núcleo que procesa MQTT es el compilado en la rama base. Las dos fotos muestran qué servicio volvió a arrancar entre una y otra, no cuántas veces arrancó el núcleo.

**Script de la traza MQTT** (y cualquier otro script de traza):
- un índice de encabezados del bus que distinga mayúsculas, y la comparación de `evento.fuente` con `lectura.fuente`;
- una espera de `nats sub` con plazo máximo: si no llegan los mensajes, el script termina con error en lugar de colgarse;
- la respuesta cruda de la consulta a InfluxDB guardada junto al resumen;
- la publicación elegida por un valor único del payload, no por "la última anterior al timestamp".
