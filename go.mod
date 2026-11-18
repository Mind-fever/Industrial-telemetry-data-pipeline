module github.com/Mind-fever/Industrial-telemetry-data-pipeline

go 1.27.4

// docs/ guarda la prueba técnica de A4, que tiene su propio programa y sus
// propias dependencias: no es parte de este módulo.
ignore ./docs

require (
	github.com/eclipse/paho.golang v0.23.0
	github.com/simonvetter/modbus v1.6.3
	go.yaml.in/yaml/v3 v3.0.6
)

require (
	github.com/goburrow/serial v0.1.0 // indirect
	github.com/gorilla/websocket v1.5.3 // indirect
	golang.org/x/net v0.43.0 // indirect
)
