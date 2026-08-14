flowchart LR
    subgraph FUENTES["Fuentes"]
        direction TB
        F1["Emulador Modbus"]
        F2["Emulador MQTT"]
    end

    subgraph INGESTA["Capa de Ingesta - mecanismos distintos, interfaz de salida comun"]
        direction TB
        I1["Adaptador Modbus - polling activo"]
        I2["Bridge MQTT nativo - pub/sub pasivo"]
    end

    PC["Procesador Central<br/>Modelo de Datos Canonico"]

    subgraph BUS["Bus de Mensajeria NATS/JetStream - frontera de desacoplamiento"]
        B1[("stream canonico")]
    end

    MP["Modulo de Persistencia<br/>backpressure/buffering"]
    REPO[("Repositorio de Series Temporales<br/>InfluxDB")]
    OBS["Observabilidad<br/>Grafana"]

    F1 --> I1
    F2 --> I2
    I1 -->|"interfaz comun"| PC
    I2 -->|"interfaz comun"| PC
    PC --> BUS
    BUS --> MP
    MP --> REPO
    REPO --> OBS