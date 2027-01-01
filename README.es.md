# Pipeline de telemetría industrial

**[Read in English](README.md)**

**Junta los datos de máquinas que hablan distintos protocolos y no los pierde, aunque se caiga la base de datos.**

`Go` · `Microservicios` · `Arquitectura orientada a eventos` · `NATS JetStream` · `MQTT` · `Modbus TCP` · `InfluxDB` · `Grafana` · `Docker` · `IoT industrial` · `Edge computing`

- **Cero pérdidas en una hora con la base caída:** 241.680 de 241.680 eventos guardados, sin duplicados.
- **Recuperación en unos 15 segundos:** es lo que tardó en escribir todo lo acumulado en esa hora.
- **2.800 eventos por segundo,** unas 47 veces la carga normal, con medio núcleo de CPU para el servicio central.

![Escrituras fallidas durante la hora de corte, en rojo, y pico de recuperación al volver la base, en verde](docs/validation/resilience-tests/2026-12-01_192611-escenario1-stop-60min/figura-12-1-informe.png)

*Una hora con la base caída. En rojo, las escrituras que fallan. En verde, el pico con el que se pone al día cuando vuelve.*

## La idea

En una planta, cada máquina habla su propio idioma: otro protocolo, otros nombres, otras unidades. Juntar esos datos suele pedir una integración a medida por equipo, y si la base se cae, lo que se midió mientras tanto se puede perder sin que nadie se entere.

Este middleware se pone en el medio. Traduce todo a un único formato, lo guarda en una cola en disco y recién lo da por entregado cuando la base confirma que lo tiene.

## Arquitectura

```mermaid
flowchart LR
    M[Equipos<br/>Modbus TCP] --> AM[Adaptador Modbus]
    Q[Equipos<br/>MQTT] --> AQ[Adaptador MQTT]
    AM -->|HTTP| N[Núcleo<br/>formato único]
    AQ -->|HTTP| N
    N --> J[(NATS JetStream<br/>cola en disco)]
    J --> P[Persistencia]
    P --> I[(InfluxDB)]
    I --> G[Grafana]
```

| Decisión | Qué resuelve |
|---|---|
| **Entrega al menos una vez** | Un evento sale de la cola solo cuando la base lo guardó. Si falla, se reintenta |
| **Escrituras idempotentes** | Cada evento tiene identidad propia: si llega dos veces, no se duplica |
| **Adaptadores desacoplados** | Se sumó MQTT sin tocar el código del núcleo. Los nombres y las unidades van en archivos YAML |
| **Límites explícitos** | Colas y buffers tienen un máximo. Si se llenan, lo que se descarta se cuenta: no hay pérdidas ocultas |
| **Pensado para el borde** | Los seis servicios comparten 2 núcleos de CPU y 672 MiB de memoria |

## Resultados

| Prueba | Resultado |
|---|---|
| Base caída una hora | 241.680 de 241.680 eventos, sin pérdidas ni duplicados |
| Capacidad | 1.200 eventos por segundo con los límites originales, y 2.800 con el doble de CPU en el núcleo |
| Latencia con carga normal | 67 a 69 ms de punta a punta. Baja a 25 a 28 ms con lotes más cortos |
| Consumo con carga normal | 0,11 núcleos de CPU y hasta 142 MiB de memoria entre los seis servicios |

La carga normal son 60 eventos por segundo. Cómo se midió y todas las corridas: [resiliencia](docs/validation/resilience-tests/resilience-tests.md), [métricas](docs/validation/metrics-analysis/metrics-analysis.md), [capacidad y latencia](docs/v2/003-capacidad-y-latencia/resultados.md) y [CPU y cortes](docs/v2/004-limite-cpu-y-corte/resultados.md).

## Hacia dónde va

Este pipeline es la base de una plataforma de agentes de IA para la industria.

| Etapa | Qué suma | Estado |
|---|---|---|
| **1. Que los datos lleguen** | Este repositorio | Hecho |
| **2. Poder preguntarles** | [Un agente de IA](https://github.com/Mind-fever/telemetry-sql-agent) que responde en lenguaje natural sobre los datos y los manuales de una planta | Funciona por separado |
| **3. Preguntar sobre datos en vivo** | El agente conectado a este pipeline | Próximo paso |
| **4. Que el sistema avise** | Un agente que detecta un problema y propone qué hacer, con aprobación de una persona | Planeado |

## Probarlo

Solo hace falta Docker. Los equipos vienen simulados.

```bash
docker compose up -d --build --wait
```

El tablero queda en http://localhost:3000 (usuario y contraseña: `admin`). Para ver cómo se recupera de un corte:

```bash
docker compose stop influxdb     # se cae la base y la cola empieza a crecer
docker compose start influxdb    # unos minutos después: se completa lo que faltaba
```

`docker compose down` detiene todo y conserva los datos. Más detalle en [deployments](deployments/README.md).

## Alcance

Es una prueba de concepto: los equipos son simulados, y las fallas y las mediciones son reales. Corrió en una sola computadora, no en una planta. Todavía no tiene TLS ni autenticación entre servicios, así que no hay que exponerlo a una red.

## Sobre el proyecto

Nació como mi Trabajo Final de Ingeniería en Informática (UCSE, Rafaela, Argentina), defendido en diciembre de 2026 con la dirección de Román Zenobi. La [documentación](docs/README.md) tiene la investigación, el diseño y la validación, y en [desafíos y decisiones](docs/desafios.md) están los problemas reales que aparecieron y cómo los resolví.

**Santiago Nicolas Martinez** · [LinkedIn](https://linkedin.com/in/santiago-n-martinez) · [GitHub](https://github.com/Mind-fever)

Licencia [MIT](LICENSE).
