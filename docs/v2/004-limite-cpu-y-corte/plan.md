# 004. Plan

Cómo se hace lo que pide la [spec](spec.md). Rama `v2-capacidad`.

## Código

| Archivo | Cambio |
|---|---|
| `cmd/nucleo/perfil.go` y su prueba | pprof con `PPROF_ESCUCHA`, en un servidor aparte. Sin la variable no se abre nada |
| `cmd/generador-carga/` | `EN_PARALELO`, 64 por defecto para poder repetir la 003 |
| `cmd/receptor-prueba/` | Contesta 204, con la demora que se le pida. Solo para comprobar el generador |
| `docker-compose.ensayo.yml` | Las variables nuevas y el receptor, en el perfil `ensayo` |
| `ensayos/capacidad/ensayo.py` | Lugares del generador, captura del perfil y CPU por fase del corte. Lo de la 003 queda igual si no se piden |
| `ensayos/capacidad/reglas_004.py` | Las reglas de la spec, sin Docker |
| `ensayos/capacidad/perfil.py` | Reparte las muestras del perfil en los grupos de la spec |
| `ensayos/capacidad/cola.py` | Todas las mediciones, en orden |
| `ensayos/capacidad/informe_004.py` | Tablas y figura de la 004, aparte de las de la 003 |

El núcleo no cambia nada más hasta ver el perfil. Las preguntas 1, 2 y 3 se miden con el mismo código y el mismo commit.

## Pruebas sin Docker

- **Go:** pprof apagado por defecto, rechazo de una dirección que no sea `127.0.0.1`, que sus rutas no aparezcan en el puerto del núcleo, `EN_PARALELO` y el
  receptor. `gofmt`, `go vet` y `go test ./...`.
- **Python, con un sistema inventado:** cada camino de la pregunta 1 (sin fallas, dos fallas, inestable, pico, causa probada, segundo sospechoso y sin
  causa), los grupos del perfil, las reglas del corte, y la cola cortada en cualquier punto.
- **Compose:** los límites y el `docker-compose.yml` de la tesis no cambian. No necesita contenedores: usa `docker compose config`.

Mientras haya otra medición en marcha, las pruebas corren de a una y sin compilar en paralelo, para no cargar la PC.

## La cola

```
python cola.py
```

- **Orden:** prueba corta, generador, pregunta 1, pregunta 2 y pregunta 3. La corrección va después, porque hay que ver el perfil.
- **La pregunta 3 va antes que la corrección** para que la PC no espere mientras se escribe el cambio. Si falta tiempo, se saltea con `--sin corte`.
- **Se retoma** con el mismo comando. Una corrida terminada no se repite; una cortada queda como está y se hace otra con nombre nuevo.
- **Si una parte se detiene o falla, sigue la próxima,** salvo que dependa de ella. El error queda en la bitácora.
- **No empieza** si hay otro contenedor en marcha o si la PC no está enchufada. No detiene ni borra nada ajeno: solo baja lo de su propio proyecto de
  Compose, `v2-capacidad`, que en la 003 quedó vacío.
- **La tapa va abierta.** Cerrarla suspende la PC aunque esté enchufada, y la corrida se corta.
- **Si la PC termina una corrida a batería,** la corrida no vale. Tampoco si no se pudo saber.
- **Un error del script** cuenta como intento solo en la ejecución en la que pasó. Al repetir el comando se conserva, se informa y se vuelve a medir.
- **La versión del código** se fija cuando la prueba corta pasa. Desde ahí, si cambia, la cola no sigue.
- **Si aparece otro contenedor** entre dos corridas, se frena y avisa.

La prueba corta recorre todos los tipos de corrida y no cuenta. Si alguno falla, la cola se detiene ahí.

## Cuánto tarda

Con los tiempos reales de la 003: una corrida tarda su duración más 1 a 1,5 minutos.

| Tanda | Corridas | Tiempo |
|---|---|---|
| Construir las imágenes y prueba corta | 5 cortas | 20 min |
| Generador y notebook | 2 de 2 min | 10 min |
| Pregunta 1 | 10 si falla 3.200 y acierta el primer sospechoso | 2 h 5 min |
| | 15 si falla 4.800 y hace falta el segundo | 3 h 10 min |
| Pregunta 2, perfiles | 27 de 3 min | 1 h 55 min |
| Pregunta 3, corte | 6 de 14 min | 1 h 30 min |
| **La cola completa** | | **6 h a 7 h 5 min** |
| Corrección, por cada cambio | 12 de 3 min | 50 min |

Puede ser más si hay escalones inestables, picos o corridas que no valen. La pregunta 1 tiene un tope de 5 h: si llega, se informa lo que haya.

## Riesgos

- **El generador comparte la PC con el sistema.** La comprobación previa lo mide sin el middleware. Durante el ensayo se vigila la CPU total.
- **256 lugares cambian la carga que ve el núcleo.** Por eso 2.400 se repite. Si con 256 falla, se informa y no se mezcla con la 003.
- **El perfil no llega a explicar la diferencia.** Se informa lo que muestre, sin completar con una suposición.
- **Más series con más carga.** Cada serie mide una vez por segundo, así que 4.800 ev/s son 4.800 series. Es parte de lo que se mide.
