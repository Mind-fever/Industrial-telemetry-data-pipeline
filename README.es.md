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
- **Los límites son explícitos.** Las colas y los buffers tienen un tamaño máximo. Si todo se llena, las lecturas se descartan y se cuentan: nunca se pierden en silencio.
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

Después del trabajo final medí lo que había quedado abierto: cuánta carga aguanta el pipeline y de dónde sale la latencia. Un generador mandó las lecturas directo al núcleo, sin los adaptadores. En esas corridas, cada evento se comparó con lo que quedó en la base, y no se perdió ninguno.

| Ensayo | Resultado |
|---|---|
| Límites originales (núcleo con 0,25 de CPU) | **Sostuvo 1.200 eventos por segundo durante 15 minutos.** 3 de 3 corridas: dos de 5 minutos y una de 15 |
| Núcleo con 0,50 de CPU | **Sostuvo 2.400 eventos por segundo durante 15 minutos.** 3 de 3 corridas: dos de 5 minutos y una de 15 |
| Latencia media a 60 eventos por segundo, espera del lote de 100 ms (por defecto) | 67 a 69 ms, 3 corridas |
| La misma carga, espera del lote de 20 ms (`ESPERA_LOTE`) | 25 a 28 ms, 3 corridas |

![Resultado de cada corrida de capacidad, y latencia media por tramo con una espera del lote de 100 y de 20 ms](ensayos/capacidad/resultados/figura.png)

Lo que estos números no dicen:

- **No se encontró el límite.** 2.400 fue la carga más alta que se probó, así que esto no muestra que el doble de CPU dé el doble de capacidad. Con los límites originales, 1.600 falló una vez y se sostuvo otra, y 2.000 y 2.400 se sostuvieron en una sola corrida de 5 minutos cada uno. Ninguno de los tres está confirmado. <!-- PENDIENTE: revisar con la 004 -->
- **La memoria de NATS es un riesgo.** Llegó a 180 de 192 MiB (94 %) en la corrida de 15 minutos a 2.400, arriba del 85 % que mis reglas toman como agotada si la corrida falla. Esta no falló. Puede ser el próximo límite, pero no se probó. <!-- PENDIENTE: revisar con la 004 -->
- **La espera de 20 ms cuesta CPU.** Suma 0,048 núcleos a 60 eventos por segundo, apenas debajo del máximo de 0,05 que había fijado, y 0,134 a 600 (una corrida), que lo supera. No se probó con un corte de la base. <!-- PENDIENTE: revisar con la 004 -->
- **Una sola notebook, con InfluxDB.** La capacidad se midió del núcleo en adelante. Las corridas de latencia sí incluyen los adaptadores.

**PENDIENTE: lo que se mide ahora.** Las reglas ya están fijadas en la [spec](docs/v2/004-limite-cpu-y-corte/spec.md).

| Pregunta | Resultado |
|---|---|
| ¿Cuál es la primera carga que falla dos veces, y por qué? | PENDIENTE |
| ¿En qué gasta CPU el núcleo? | PENDIENTE |
| ¿La espera de 20 ms aguanta un corte de la base de 10 minutos? | PENDIENTE |

Reglas, todas las corridas y datos crudos: [resultados](docs/v2/003-capacidad-y-latencia/resultados.md).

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
docker compose start influxdb        # esperar unos minutos antes de este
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
