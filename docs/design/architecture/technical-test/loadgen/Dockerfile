FROM golang:1.25-alpine AS build
WORKDIR /src
COPY main.go .
RUN go mod init prueba && go get github.com/nats-io/nats.go@v1.47.0 github.com/simonvetter/modbus@v1.6.3 && go mod tidy && CGO_ENABLED=0 go build -o /loadgen .
FROM alpine:3.22
COPY --from=build /loadgen /loadgen
ENTRYPOINT ["/loadgen"]
