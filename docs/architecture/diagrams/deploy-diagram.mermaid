flowchart TB
    subgraph HOST["Estacion de trabajo - host unico"]
        subgraph NET["Red interna Docker - bridge"]
            C1["contenedor: modbus-emulator (Go)"]
            C2["contenedor: mqtt-emulator (Go)"]
            C3["contenedor: modbus-adapter (Go) - limite mem/cpu"]
            C4["contenedor: nats - JetStream + MQTT habilitado - limite mem/cpu"]
            C5["contenedor: processor (Go, Modelo Canonico) - limite mem/cpu"]
            C6["contenedor: persistence (Go) - limite mem/cpu"]
            C7["contenedor: influxdb - limite mem/cpu"]
            C8["contenedor: grafana - puerto publicado hacia el host"]
        end
    end

    C1 --> C3
    C2 -->|"bridge MQTT nativo"| C4
    C3 -->|"raw subjects"| C4
    C4 -->|"raw subjects"| C5
    C5 -->|"canonical stream - JetStream"| C4
    C4 -->|"canonical stream - JetStream"| C6
    C6 --> C7
    C7 --> C8