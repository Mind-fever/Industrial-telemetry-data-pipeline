# Industrial Telemetry Data Pipeline

**[Leer en español](README.es.md)**

Middleware in Go that collects data from industrial equipment speaking different protocols, turns it into a single event format and keeps it safe when the database goes down.

**In a one-hour database outage, all 241,680 expected events ended up stored: none lost, none duplicated.** Once the database was back, the backlog of 216,270 events was cleared in about 15 seconds.

![Failed writes during the one-hour outage, in red, and the recovery peak when the database comes back, in green](docs/validation/resilience-tests/2026-12-01_192611-escenario1-stop-60min/figura-12-1-informe.png)

*The one-hour outage, seen from the Grafana dashboard. Red: failed writes. Green: successful writes.*

This was my final degree project in Informatics Engineering. The equipment is simulated; the pipeline, the failures and the measurements are real.

## The problem

In a plant, one machine exposes numbered registers over Modbus and another publishes JSON over MQTT. Each has its own names, units and timing. Putting that data together usually means a custom integration per machine, and if the database fails, whatever was measured in the meantime can be lost without anyone noticing.

## How it works

```mermaid
flowchart LR
    M[Modbus TCP<br/>equipment] --> AM[Modbus adapter]
    Q[MQTT<br/>equipment] --> AQ[MQTT adapter]
    AM -->|HTTP| N[Core<br/>names, SI units, identity]
    AQ -->|HTTP| N
    N --> J[(NATS JetStream<br/>queue on disk)]
    J --> P[Persistence]
    P --> I[(InfluxDB)]
    I --> G[Grafana]
```

1. **Adapters** speak each protocol and keep a bounded buffer in memory in case the core is not available.
2. **The core** maps every reading to one canonical event: source, asset, variable, SI unit, value and timestamp in nanoseconds.
3. **NATS JetStream** stores the events on disk until they are written.
4. **Persistence** writes them to InfluxDB and only then confirms them to the queue.

## Key design decisions

- **Confirm only after writing.** An event leaves the queue when InfluxDB has accepted it. If the write fails, JetStream delivers it again.
- **Every event has an identity.** Source, asset, variable and timestamp identify it, so a repeated delivery lands on the same point instead of creating a duplicate.
- **The core does not know the machines.** Names, units and scales live in YAML files. Adding the MQTT source did not change the code of the core, the persistence service or the dashboard.
- **Limits are explicit.** Queues and buffers have a maximum size. When everything fills up, readings are discarded and counted, so that loss is visible.
- **Small on purpose.** The six middleware services share a budget of 2 CPU cores and 672 MiB of memory, designed with an edge device in mind.

## Results

| Test | Result |
|---|---|
| Normal operation, 10 minutes, two sources | 36,000 of 36,000 events stored |
| Database stopped for 60 minutes (1 run) | 241,680 of 241,680 stored, no duplicates |
| Database paused for 10 minutes (3 runs) | All events stored in every run, no duplicates |
| Forced overload: reduced queue and buffers, 10-minute outage | 12,905 of 61,560 readings discarded, exactly the number the adapters counted |
| Normal load, 60 events per second (3 runs of 60 minutes) | 65 to 70 ms average latency from reading to stored |
| Resources under normal load | 0.11 CPU cores and up to 142 MiB of memory, for the six services together |

The overload test is there on purpose: I wanted to see how the system behaves past its limits, not only within them.

![Overload test: the queue fills first, then the adapter buffers, and only then readings are discarded](docs/validation/resilience-tests/2026-12-02_025511-escenario3-saturacion-4mib-buffer3600-600s/figura-saturacion.png)

*Overload test. The queue fills up first, then the buffers of the adapters, and only then do readings start to be discarded.*

Methodology and evidence for each run (in Spanish): [functional tests](docs/validation/functional-tests/functional-tests.md), [resilience tests](docs/validation/resilience-tests/resilience-tests.md) and [metrics](docs/validation/metrics-analysis/metrics-analysis.md).

## Capacity and latency

After the degree project I measured what it had left open: how much load the pipeline can hold, where the latency comes from, and what happens in an outage with a shorter batch wait. In the capacity and outage tests, a load generator sent readings straight to the core, without the adapters. In those runs every event was compared with what ended up in the database, and none was lost.

| Test | Result |
|---|---|
| Original limits (core with 0.25 CPU) | **Held 1,200 events per second** in 3 of 3 runs: two of 5 minutes and one of 15 |
| Core with 0.50 CPU | **Held 2,800 events per second, about 47 times the normal load,** in 3 of 3 runs: two of 10 minutes and one of 15. At 2,400, 1 of 3 failed (see below) |
| Database stopped for 10 minutes at the normal load, 60 events per second | 6 of 6 runs with nothing lost or duplicated: 3 with a batch wait of 100 ms and 3 with 20 ms. Caught up in 3.8 to 5.4 seconds |
| Average latency at 60 events per second, batch wait of 100 ms (default) | 67 to 69 ms, 3 runs, with the adapters. Of that, 52 to 53 ms is waiting in the queue and for the batch |
| Same load, batch wait of 20 ms (`ESPERA_LOTE`, in `docker-compose.ensayo.yml`) | 25 to 28 ms, 3 runs, with the adapters |

![Runs at each load, CPU of the core at 600 and 2,400 events per second, and time to catch up after the outage](ensayos/capacidad/resultados-004/figura-en.png)

What these numbers do not say:

- **2,800 is not the limit of the system.** Nothing higher was tested, because the load generator, on the same laptop, did not pass my check for higher loads. The limit was not found.
- **One of the 3 runs at 2,400 failed.** NATS stopped confirming in time for a few seconds and the load generator fell 7.7 seconds behind; the maximum I had set was 1. No event was lost. The cause is not proven: NATS memory is the suspect, but two other runs reached 179.6 MiB, against 167.8 in the failed one, and held.
- **With the original limits, nothing above 1,200 is confirmed.** 1,600 failed once and held once, and 2,000 and 2,400 held in a single 5-minute run each. Later there were 3 runs of 3 minutes at 1,600 and 3 at 2,400, which held, but they are too short to measure capacity.
- **The 20 ms wait is proposed, not applied.** It survived the outage, but it costs CPU: at 60 events per second it adds on average 0.040 cores in the outage test and 0.048 in the latency test, under the 0.05 I had set as the maximum. At 600 it adds 0.134 (one run), which is over it. The default is still 100 ms.
- **Where the core spends its CPU is not known.** The profiles came out incomplete and I do not draw conclusions from them: [what happened](docs/v2/004-limite-cpu-y-corte/resultados.md#en-qué-gasta-sin-respuesta) (in Spanish).
- **One laptop, with InfluxDB.**

Rules, every run and raw data (in Spanish): [1,200 events per second and latency](docs/v2/003-capacidad-y-latencia/resultados.md), and [2,800 events per second, CPU and outage](docs/v2/004-limite-cpu-y-corte/resultados.md).

## Limitations

- All tests used simulated equipment on a single x86 computer with Docker. It has not run in a plant or on the target ARM device.
- The outages tested affect the database. The buffer of the adapters lives in memory, so it is lost if an adapter restarts.
- There is no TLS or authentication between services, which was outside the scope of the project. It should not be exposed to a network as it is.

## Stack

| Area | Technology |
|---|---|
| Services | Go |
| Industrial protocols | Modbus TCP, MQTT 5.0 |
| Messaging | NATS JetStream |
| Storage and dashboards | InfluxDB, Grafana |
| Environment | Docker Compose |

## Run it locally

You need Docker with Compose. The simulators are included, so no equipment is needed.

```bash
docker compose up -d --build --wait
```

Open Grafana at http://localhost:3000 (user and password: `admin`). The home page is the pipeline health dashboard.

**See it recover from an outage:**

```bash
docker compose stop influxdb         # the queue starts to grow
```

Wait a few minutes and start it again:

```bash
docker compose start influxdb
```

While the database is down, the dashboard has no data and the queue can be seen at http://localhost:8222/jsz?streams=true. When it comes back, the missing period fills in with its original timestamps.

```bash
docker compose down                  # stops everything and keeps the data
go test ./...                        # unit tests, needs Go
```

More about the environment (in Spanish): [deployments/README.md](deployments/README.md).

## Project structure

| Path | Contents |
|---|---|
| `cmd/` | One program per service, plus the two equipment simulators |
| `internal/` | Code shared by the services |
| `config/` | Mapping of each source and configuration of the adapters |
| `deployments/` | Configuration of NATS, Mosquitto and Grafana, with the dashboards |
| `scripts/` | Measurement and failure injection scripts |
| `docs/` | Research, design and validation [documents](docs/README.md) (in Spanish) |

## About the project

Final degree project in Informatics Engineering, Universidad Católica de Santiago del Estero (UCSE), Rafaela, Argentina. Defended in December 2026. The original title is *"Diseño, implementación y evaluación de un middleware de integración de telemetría industrial heterogénea en el borde"*.

- **Author:** Santiago Martinez · [LinkedIn](https://linkedin.com/in/santiago-n-martinez) · [GitHub](https://github.com/Mind-fever)
- **Advisor:** Román Zenobi

**Related project:** [an AI agent](https://github.com/Mind-fever/telemetry-sql-agent) that answers plain-language questions about an industrial plant. The next step is to connect it to the data this pipeline stores.

License: [MIT](LICENSE).
