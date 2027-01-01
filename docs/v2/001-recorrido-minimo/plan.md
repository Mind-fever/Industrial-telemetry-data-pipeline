# Plan

## Decisiones

1. **La persistencia elige la base con `DESTINO`** (`influx` por defecto, `timescale`). El consumo, los
   acks y las reentregas son el mismo código para las dos: solo cambia quién escribe el lote. Así la tesis
   sigue igual y la etapa 2 compara las bases y no dos programas.
2. **Un lote es una sentencia `insert ... select from unnest(...)`**. Entra entero o no entra. Los errores
   de PostgreSQL se clasifican por su código, con el mismo criterio que ya se usaba con InfluxDB: si la
   culpa es de un evento se aísla uno por uno; si es de la base se devuelve el lote a NATS.
3. **Identidad: `(activo, variable, ts_ns, fuente)`.** TimescaleDB obliga a sumar a la clave la columna de
   partición, `hora`. Como `hora` se calcula a partir de `ts_ns`, no cambia qué es un repetido, y una
   restricción de la tabla lo garantiza.
4. **`on conflict do nothing`.** Si llega la misma identidad con otro valor queda el primero. En InfluxDB
   queda el último. Un evento es un hecho: no se corrige pisándolo.
5. **Imagen `-oss` de TimescaleDB**: solo código Apache 2.0, y trae pgvector. Deja afuera la compresión y
   los agregados continuos, que tienen la licencia de Timescale.
6. **Esquema `telemetria` aparte de `public`.** El script de permisos del agente rehace los de `public` y no
   lo toca, y su validador no acepta tablas con esquema. A las mediciones se llega solo por la herramienta.
7. **Las herramientas viven en el repo del agente** (`tools.py`), y las usan el grafo y el servidor MCP.

## Piezas

- `cmd/persistencia/timescale.go`, `deployments/timescale/01-esquema.sh`, `docker-compose.v2.yml`.
- En el repositorio del [agente](https://github.com/Mind-fever/telemetry-sql-agent): spec `003-modo-herramientas`, primera parte.
- `pruebas/recorrido_minimo/`.
