# 004. Tareas

Los commits y el push los hace Santiago. Las marcadas con (S) son suyas.

## Spec

- [x] T01 Spec, plan y tareas.
- [x] T02 (S) Aprobar la spec.

## Código y pruebas, sin Docker y sin frenar

- [x] T03 pprof en el núcleo, apagado por defecto, con pruebas.
- [x] T04 `EN_PARALELO` en el generador y `cmd/receptor-prueba`, con pruebas.
- [x] T05 Variables nuevas en `docker-compose.ensayo.yml`. Comprobar que el Compose de la tesis no cambió.
- [x] T06 `ensayo.py`: lugares, perfil y CPU por fase del corte.
- [x] T07 `reglas_004.py`: comprobación del generador, escalones, sospechosos y causa, con pruebas.
- [x] T08 `perfil.py`: grupos y CPU por evento, con pruebas.
- [x] T09 `cola.py`: orden, retomar y condiciones para empezar, con pruebas de cada corte.
- [x] T10 `gofmt`, `go vet`, `go test ./...` y `pytest`.
- [x] T11 (S) Commit de la spec, el código y los scripts, antes de medir.
- [x] T12 (S) Confirmar que Docker está libre.

## Medición, una sola cola

- [x] T13 Prueba corta de cada tipo. No cuenta.
- [x] T14 Generador y notebook.
- [x] T15 Pregunta 1.
- [x] T16 Pregunta 2, perfiles.
- [x] T17 Pregunta 3, corte.
- [ ] T18 (S) Commit de los resultados.

## Corrección, solo si el perfil muestra algo corregible

No se hace: los perfiles quedaron incompletos.

- [ ] T19 Un cambio en el núcleo, con pruebas.
- [ ] T20 (S) Commit del cambio.
- [ ] T21 Antes y después. Se queda o se revierte según la regla.
- [ ] T22 Un segundo cambio, solo si hay tiempo.

## Cierre

- [x] T23 `resultados.md`, tablas y figura, con las fallas y lo que no se midió.
- [ ] T24 Un revisor aparte, contra los datos crudos, y correcciones.
- [ ] T25 README en los dos idiomas y borrador del post, solo con lo confirmado.
- [ ] T26 (S) Commit final.
