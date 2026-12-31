# 003. Tareas

Los commits los hace Santiago. Las marcadas con (S) son suyas.

## Preparación, 30 y 31/12

- [x] T01 (S) Crear la rama `v2-capacidad` desde `main`.
- [x] T02 Copiar spec, plan y tareas a `docs/v2/003-capacidad-y-latencia/`.
- [x] T03 Histograma por fuente y tramo, y `GET /latencias`, con pruebas.
- [x] T04 `ESPERA_LOTE` solo para telemetría, con prueba de valores inválidos.
- [x] T05 Etiqueta `instancia` del núcleo, opcional, con prueba de que sin la variable no cambia nada.
- [x] T06 Generador: atraso, lugares ocupados, tiempo de respuesta y motivo de los reintentos, con prueba de la regla del atraso.
- [x] T07 Archivos de Compose del ensayo y del reparto. Comprobar que el `docker-compose.yml` de la tesis no cambió.
- [x] T08 `ensayo.py`, `serie.py` e `informe.py`, con pruebas de las reglas: sostenido, no válida, elección, recurso agotado y
      límite de la notebook.
- [x] T09 `gofmt`, `go vet` y `go test ./...` sin errores.
- [x] T10 Prueba corta de cada tipo de corrida, que no cuenta. Tiene que mostrar los tres tramos, el reparto entre copias y si `blkio` sirve
      para NATS (no sirve: se lee `/proc/1/io`).
- [x] T11 (S) Commit de condiciones, código y scripts, antes de medir.

## Medición, 1 y 2/1

- [x] T12 (S) PC enchufada, sin suspensión ni otro uso, y sin otros contenedores en marcha.
- [x] T13 Tanda A1. Frenar y ver qué se agotó.
- [x] T13b Agregado del 31/12: repetir 1.600 y buscar el escalón que falla dos veces (`a1-causa`). Ninguno falló dos veces.
- [x] T14 Tanda A2.
- [x] T15 Tanda B1.
- [x] T16 Tanda B2. No se corrió: por la regla de B1 queda la espera de 100 ms.
- [x] T17 Tanda A3. No se corrió: no se identificó la causa del límite.
- [x] T17b Agregado del 31/12: 2 corridas más de 100 ms y de 20 ms (`b1-20ms`).

## Cierre, 3/1 (el 4/1 es margen)

- [x] T18 `resultados.md`, con las corridas fallidas y no válidas incluidas y lo que no se midió.
- [x] T19 Elegir el valor por defecto de `ESPERA_LOTE` según la regla. Queda 100 ms.
- [x] T20 Figura y tablas para el README.
- [x] T21 Revisión de alguien que no escribió el código, contra los datos crudos, y correcciones.
- [x] T22 Borrador del post, fuera del repo.
- [ ] T23 (S) Commit final.
