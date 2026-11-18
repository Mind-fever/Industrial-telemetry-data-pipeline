# Imagen de los componentes propios (A8 a A10). Un solo Dockerfile para todos:
# el componente se elige con el argumento COMPONENTE, que es el nombre de su
# carpeta en cmd/ (por ejemplo, simulador-modbus).

# Compilación: binario estático, sin dependencias de C.
FROM golang:1.27.4-alpine@sha256:70bd7ddea8b6cbe5d6943cde279d6b67feb10cc924fb9100d1d8757c1575b280 AS compilacion
ARG COMPONENTE
WORKDIR /src
# Primero solo las dependencias, para que Docker reuse esta capa si no cambian.
COPY go.mod go.sum ./
RUN go mod download
COPY cmd ./cmd
COPY internal ./internal
RUN CGO_ENABLED=0 go build -trimpath -o /componente ./cmd/${COMPONENTE}

# Ejecución: Alpine en lugar de una imagen vacía, porque las comprobaciones de
# salud de Compose necesitan herramientas como nc o wget.
FROM alpine:3.24.4@sha256:f59abe656b692d901e184be3445e084786602108599d2a51d229c0f5a48c71bf
COPY --from=compilacion /componente /componente
USER nobody
ENTRYPOINT ["/componente"]
