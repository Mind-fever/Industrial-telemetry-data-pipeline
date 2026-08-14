flowchart LR
    classDef raw fill:#fde3cf,stroke:#e07b39,color:#000
    classDef canonical fill:#cfe3fd,stroke:#3b7dd8,color:#000
    classDef store fill:#d6f5d6,stroke:#3a9d3a,color:#000
    classDef proc fill:#f5f5f5,stroke:#888,color:#000

    EM["Emulador Modbus"]
    EQ["Emulador MQTT"]
    AM["Adaptador Modbus"]:::proc
    NB["Bridge MQTT nativo de NATS"]:::proc
    RAW[("NATS: subjects crudos")]:::raw
    PC["Procesador Central<br/>+ Modelo de Datos Canonico"]:::proc
    CAN[("NATS JetStream: stream canonico")]:::canonical
    MP["Modulo de Persistencia"]:::proc
    IDB[("InfluxDB")]:::store
    GR["Grafana"]:::proc

    EM -->|"Modbus TCP - polling"| AM
    AM -->|"dato crudo"| RAW
    EQ -->|"MQTT pub/sub"| NB
    NB -->|"payload traducido"| RAW
    RAW -->|"suscripcion"| PC
    PC -->|"registro canonico"| CAN
    CAN -->|"consumidor durable + ack"| MP
    MP -->|"Line Protocol - measurement: process_variables"| IDB
    AM -.->|"metricas propias"| IDB
    PC -.->|"metricas propias"| IDB
    MP -.->|"metricas propias + /varz /jsz de NATS - measurement: pipeline_health"| IDB
    IDB -->|"data source nativo"| GR