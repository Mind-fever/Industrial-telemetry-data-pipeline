# Industrial Telemetry Data Pipeline

**[Leer en español](README.es.md)**

**Collects data from machines that speak different protocols, and does not lose it even when the database goes down.**

`Go` · `Microservices` · `Event-driven architecture` · `NATS JetStream` · `MQTT` · `Modbus TCP` · `InfluxDB` · `Grafana` · `Docker` · `Industrial IoT` · `Edge computing`

- **Zero data loss in a one-hour database outage:** 241,680 of 241,680 events stored, no duplicates.
- **Recovery in about 15 seconds:** the time it took to write everything that piled up in that hour.
- **2,800 events per second,** about 47 times the normal load, with half a CPU core for the central service.

![Failed writes during the one-hour outage, in red, and the recovery peak when the database comes back, in green](docs/validation/resilience-tests/2026-12-01_192611-escenario1-stop-60min/figura-12-1-informe.png)

*One hour with the database down. Red: writes that fail. Green: the peak as it catches up when the database returns.*

## The idea

In a plant, every machine speaks its own language: a different protocol, different names, different units. Putting that data together usually takes a custom integration per machine, and if the database goes down, whatever was measured in the meantime can be lost without anyone noticing.

This middleware sits in between. It translates everything into a single format, keeps it in a queue on disk, and only marks it as delivered once the database confirms it has it.

## Architecture

```mermaid
flowchart LR
    M[Modbus TCP<br/>equipment] --> AM[Modbus adapter]
    Q[MQTT<br/>equipment] --> AQ[MQTT adapter]
    AM -->|HTTP| N[Core<br/>single format]
    AQ -->|HTTP| N
    N --> J[(NATS JetStream<br/>queue on disk)]
    J --> P[Persistence]
    P --> I[(InfluxDB)]
    I --> G[Grafana]
```

| Decision | What it solves |
|---|---|
| **At-least-once delivery** | An event leaves the queue only when the database has stored it. If that fails, it is retried |
| **Idempotent writes** | Every event has its own identity: if it arrives twice, it is not duplicated |
| **Decoupled adapters** | MQTT was added without touching the code of the core. Names and units live in YAML files |
| **Explicit limits** | Queues and buffers have a maximum. If they fill up, what is discarded is counted: no hidden losses |
| **Designed for the edge** | The six services share 2 CPU cores and 672 MiB of memory |

## Results

| Test | Result |
|---|---|
| Database down for one hour | 241,680 of 241,680 events, nothing lost or duplicated |
| Capacity | 1,200 events per second with the original limits, and 2,800 with twice the CPU for the core |
| Latency under normal load | 67 to 69 ms end to end. Down to 25 to 28 ms with shorter batches |
| Resources under normal load | 0.11 CPU cores and up to 142 MiB of memory, for the six services together |

Normal load is 60 events per second. How it was measured, with every run (in Spanish): [resilience](docs/validation/resilience-tests/resilience-tests.md), [metrics](docs/validation/metrics-analysis/metrics-analysis.md), [capacity and latency](docs/v2/003-capacidad-y-latencia/resultados.md), and [CPU and outages](docs/v2/004-limite-cpu-y-corte/resultados.md).

## Where it is going

This pipeline is the foundation of an AI agent platform for industry.

| Stage | What it adds | Status |
|---|---|---|
| **1. Get the data there** | This repository | Done |
| **2. Ask it questions** | [An AI agent](https://github.com/Mind-fever/telemetry-sql-agent) that answers plain-language questions about the data and manuals of a plant | Works on its own |
| **3. Ask about live data** | The agent connected to this pipeline | Next step |
| **4. Let the system speak up** | An agent that detects a problem and proposes what to do, with a person approving it | Planned |

## Try it

All you need is Docker. The equipment is simulated.

```bash
docker compose up -d --build --wait
```

The dashboard is at http://localhost:3000 (user and password: `admin`). To see it recover from an outage:

```bash
docker compose stop influxdb     # the database goes down and the queue starts to grow
docker compose start influxdb    # a few minutes later: the missing data fills in
```

`docker compose down` stops everything and keeps the data. More detail (in Spanish) in [deployments](deployments/README.md).

## Scope

This is a proof of concept: the equipment is simulated, while the failures and the measurements are real. It ran on a single computer, not in a plant. It does not have TLS or authentication between services yet, so it should not be exposed to a network.

## About the project

It started as my final degree project in Informatics Engineering (UCSE, Rafaela, Argentina), defended in December 2026 and supervised by Román Zenobi. The [documentation](docs/README.md) covers the research, design and validation, and [challenges and decisions](docs/desafios.md) describes the real problems that came up and how I solved them (both in Spanish).

**Santiago Martinez** · [LinkedIn](https://linkedin.com/in/santiago-n-martinez) · [GitHub](https://github.com/Mind-fever)

[MIT](LICENSE) License.
