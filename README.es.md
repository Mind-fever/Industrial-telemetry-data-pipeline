# Pipeline de telemetría industrial

**[Read in English](README.md)**

Middleware en Go que junta datos de equipos industriales que hablan protocolos distintos, los lleva a un único formato de evento y los mantiene a salvo cuando se cae la base de datos.

**En un corte de la base de una hora, los 241.680 eventos esperados quedaron guardados: ninguno perdido, ninguno duplicado.** Cuando la base volvió, los 216.270 eventos acumulados se escribieron en unos 15 segundos.

![Escrituras fallidas durante la hora de corte, en rojo, y pico de recuperación al volver la base, en verde](docs/validation/resilience-tests/2026-12-01_192611-escenario1-stop-60min/figura-12-1-informe.png)

*La hora de corte, vista desde el tablero de Grafana. En rojo, las escrituras fallidas; en verde, las exitosas.*

Es mi Trabajo Final de Ingeniería en Informática. Los equipos son simulados; el pipeline, las fallas y las mediciones son reales.

## El problema

En una planta, una máquina expone registros numerados por Modbus y otra publica JSON por MQTT. Cada una tiene sus nombres, sus unidades y sus tiempos. Juntar esos datos suele requerir una integración a medida por máquina y, si falla la base, lo que se midió mientras tanto se puede perder sin que nadie se entere.

## Cómo funciona

```mermaid
flowchart LR
    M[Equipos<br/>Modbus TCP] --> AM[Adaptador Modbus]
    Q[Equipos<br/>MQTT] --> AQ[Adaptador MQTT]
    AM -->|HTTP| N[Núcleo<br/>nombres, unidades SI, identidad]
    AQ -->|HTTP| N
    N --> J[(NATS JetStream<br/>cola en disco)]
    J --> P[Persistencia]
    P --> I[(InfluxDB)]
    I --> G[Grafana]
```

1. **Los adaptadores** hablan cada protocolo y tienen un buffer acotado en memoria, por si el núcleo no está disponible.
2. **El núcleo** lleva cada lectura a un evento canónico: fuente, activo, variable, unidad del SI, valor y timestamp en nanosegundos.
3. **NATS JetStream** guarda los eventos en disco hasta que se escriben.
4. **La persistencia** los escribe en InfluxDB y recién entonces los confirma en la cola.

## Decisiones de diseño

- **Confirmar solo después de escribir.** Un evento sale de la cola cuando InfluxDB lo aceptó. Si la escritura falla, JetStream lo vuelve a entregar.
- **Cada evento tiene identidad.** La forman la fuente, el activo, la variable y el timestamp. Así, una entrega repetida cae sobre el mismo punto en lugar de crear un duplicado.
- **El núcleo no conoce las máquinas.** Los nombres, las unidades y las escalas están en archivos YAML. Sumar la fuente MQTT no cambió el código del núcleo, de la persistencia ni del tablero.
- **Los límites son explícitos.** Las colas y los buffers tienen un tamaño máximo. Si todo se llena, las lecturas se descartan y se cuentan, así que esa pérdida queda a la vista.
- **Chico a propósito.** Los seis servicios del middleware comparten un presupuesto de 2 núcleos de CPU y 672 MiB de memoria, pensado para un dispositivo de borde.

## Resultados

| Ensayo | Resultado |
|---|---|
| Operación normal, 10 minutos, dos fuentes | 36.000 de 36.000 eventos guardados |
| Base detenida 60 minutos (1 corrida) | 241.680 de 241.680 guardados, sin duplicados |
| Base pausada 10 minutos (3 corridas) | Todos los eventos guardados en cada corrida, sin duplicados |
| Saturación forzada: cola y buffers reducidos, corte de 10 minutos | 12.905 de 61.560 lecturas descartadas, exactamente las que contaron los adaptadores |
| Carga normal, 60 eventos por segundo (3 corridas de 60 minutos) | 65 a 70 ms de latencia media desde la lectura hasta que queda guardada |
| Recursos con carga normal | 0,11 núcleos de CPU y hasta 142 MiB de memoria entre los seis servicios |

La saturación está a propósito: quería ver cómo se comporta el sistema más allá de sus límites, y no solo dentro de ellos.

![Saturación: primero se llena la cola, después los buffers de los adaptadores y recién entonces se descartan lecturas](docs/validation/resilience-tests/2026-12-02_025511-escenario3-saturacion-4mib-buffer3600-600s/figura-saturacion.png)

*Ensayo de saturación. Primero se llena la cola, después los buffers de los adaptadores y recién entonces empiezan los descartes.*

Procedimiento y evidencia de cada corrida: [pruebas funcionales](docs/validation/functional-tests/functional-tests.md), [resiliencia](docs/validation/resilience-tests/resilience-tests.md) y [métricas](docs/validation/metrics-analysis/metrics-analysis.md).

## Capacidad y latencia

Después del trabajo final medí lo que había quedado abierto: cuánta carga aguanta el pipeline, de dónde sale la latencia y qué pasa en un corte si se baja la espera. En las pruebas de capacidad y en las del corte, un generador mandó las lecturas directo al núcleo, sin los adaptadores. En esas corridas, cada evento se comparó con lo que quedó en la base, y no se perdió ninguno.

| Ensayo | Resultado |
|---|---|
| Límites originales (núcleo con 0,25 de CPU) | **Sostuvo 1.200 eventos por segundo** en 3 de 3 corridas: dos de 5 minutos y una de 15 |
| Núcleo con 0,50 de CPU | **Sostuvo 2.800 eventos por segundo, unas 47 veces la carga nominal,** en 3 de 3 corridas: dos de 10 minutos y una de 15. A 2.400 falló 1 de 3 (ver abajo) |
| Base detenida 10 minutos a la carga nominal, 60 eventos por segundo | 6 de 6 corridas sin pérdidas ni duplicados: 3 con una espera del lote de 100 ms y 3 con 20 ms. Al día en 3,8 a 5,4 segundos |
| Latencia media a 60 eventos por segundo, espera del lote de 100 ms (por defecto) | 67 a 69 ms, 3 corridas, con los adaptadores. De ahí, 52 a 53 ms son la espera en la cola y del lote |
| La misma carga, espera del lote de 20 ms (`ESPERA_LOTE`, en `docker-compose.ensayo.yml`) | 25 a 28 ms, 3 corridas, con los adaptadores |

![Corridas a cada carga, CPU del núcleo a 600 y 2.400 eventos por segundo, y tiempo hasta ponerse al día después del corte](ensayos/capacidad/resultados-004/figura.png)

Lo que estos números no dicen:

- **2.800 no es el límite del sistema.** No se probó más arriba porque el generador de carga, en la misma notebook, no pasó mi comprobación para cargas mayores. El límite no se encontró.
- **Una de las 3 corridas a 2.400 falló.** NATS dejó de confirmar a tiempo por unos segundos y el generador se atrasó 7,7 segundos; el máximo que había fijado era 1. No se perdió ningún evento. La causa no está probada: la memoria de NATS es la sospechosa, pero otras dos corridas llegaron a 179,6 MiB, contra 167,8 de la que falló, y se sostuvieron.
- **Con los límites originales, más de 1.200 no está confirmado.** 1.600 falló una vez y se sostuvo otra, y 2.000 y 2.400 se sostuvieron en una sola corrida de 5 minutos cada uno. Después hubo 3 corridas de 3 minutos a 1.600 y 3 a 2.400, sostenidas, pero son muy cortas para medir capacidad.
- **La espera de 20 ms está propuesta, no aplicada.** Aguantó el corte, pero cuesta CPU: a 60 eventos por segundo suma en promedio 0,040 núcleos en el ensayo del corte y 0,048 en el de latencia, debajo del máximo de 0,05 que había fijado. A 600 suma 0,134 (una corrida) y lo supera. El valor por defecto sigue en 100 ms.
- **No se sabe en qué gasta CPU el núcleo.** Los perfiles quedaron incompletos y no los uso para concluir: [qué pasó](docs/v2/004-limite-cpu-y-corte/resultados.md#en-qué-gasta-sin-respuesta).
- **Una sola notebook, con InfluxDB.**

Reglas, todas las corridas y datos crudos: [1.200 eventos por segundo y latencia](docs/v2/003-capacidad-y-latencia/resultados.md), y [2.800 eventos por segundo, CPU y corte](docs/v2/004-limite-cpu-y-corte/resultados.md).

## Límites

- Todos los ensayos usaron equipos simulados, en una sola computadora x86 con Docker. No corrió en una planta ni en el dispositivo ARM de referencia.
- Los cortes ensayados son de la base de datos. El buffer de los adaptadores está en memoria, así que se pierde si un adaptador se reinicia.
- No hay TLS ni autenticación entre los servicios, porque quedó fuera del alcance del trabajo. Así como está, no hay que exponerlo a una red.

## Tecnologías

| Área | Tecnología |
|---|---|
| Servicios | Go |
| Protocolos industriales | Modbus TCP, MQTT 5.0 |
| Mensajería | NATS JetStream |
| Almacenamiento y tableros | InfluxDB, Grafana |
| Entorno | Docker Compose |

## Cómo probarlo

Hace falta Docker con Compose. Los simuladores están incluidos, así que no se necesita ningún equipo.

```bash
docker compose up -d --build --wait
```

Grafana queda en http://localhost:3000 (usuario y contraseña: `admin`). La página de inicio es el tablero de salud del pipeline.

**Para ver cómo se recupera de un corte:**

```bash
docker compose stop influxdb         # la cola empieza a crecer
```

Esperar unos minutos y volver a arrancarla:

```bash
docker compose start influxdb
```

Con la base caída, el tablero queda sin datos y la cola se puede ver en http://localhost:8222/jsz?streams=true. Cuando vuelve, el tramo que faltaba se completa con sus timestamps originales.

```bash
docker compose down                  # detiene todo y conserva los datos
go test ./...                        # pruebas unitarias, necesita Go
```

Más detalle del entorno: [deployments/README.md](deployments/README.md).

## Estructura

| Ruta | Contenido |
|---|---|
| `cmd/` | Un programa por servicio, más los dos simuladores de equipos |
| `internal/` | Código compartido entre los servicios |
| `config/` | Mapeo de cada fuente y configuración de los adaptadores |
| `deployments/` | Configuración de NATS, Mosquitto y Grafana, con los tableros |
| `scripts/` | Scripts de medición y de inyección de fallas |
| `docs/` | [Documentos](docs/README.md) de investigación, diseño y validación |

## Sobre el proyecto

Trabajo Final de Ingeniería en Informática, Universidad Católica de Santiago del Estero (UCSE), sede Rafaela. Defendido en diciembre de 2026. Título original: *"Diseño, implementación y evaluación de un middleware de integración de telemetría industrial heterogénea en el borde"*.

- **Autor:** Santiago Nicolas Martinez · [LinkedIn](https://linkedin.com/in/santiago-n-martinez) · [GitHub](https://github.com/Mind-fever)
- **Director:** Román Zenobi

**Proyecto relacionado:** [un agente de IA](https://github.com/Mind-fever/telemetry-sql-agent) que responde preguntas en lenguaje natural sobre una planta industrial. El próximo paso es conectarlo a los datos que guarda este pipeline.

Licencia: [MIT](LICENSE).
