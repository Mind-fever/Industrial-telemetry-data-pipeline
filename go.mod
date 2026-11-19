module github.com/Mind-fever/Industrial-telemetry-data-pipeline

go 1.27.4

// docs/ guarda la prueba técnica de A4, que tiene su propio programa y sus
// propias dependencias: no es parte de este módulo.
ignore ./docs

require (
	github.com/eclipse/paho.golang v0.23.0
	github.com/nats-io/nats.go v1.47.0
	github.com/simonvetter/modbus v1.6.3
	go.yaml.in/yaml/v3 v3.0.6
)

require (
	github.com/goburrow/serial v0.1.0 // indirect
	github.com/gorilla/websocket v1.5.3 // indirect
	github.com/klauspost/compress v1.18.0 // indirect
	github.com/nats-io/nkeys v0.4.11 // indirect
	github.com/nats-io/nuid v1.0.1 // indirect
	golang.org/x/crypto v0.41.0 // indirect
	golang.org/x/net v0.43.0 // indirect
	golang.org/x/sys v0.35.0 // indirect
)
