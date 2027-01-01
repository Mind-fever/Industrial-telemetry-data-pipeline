# Qué obliga a cambiar en el agente y qué no

## Obliga a cambiar

1. **Una segunda fuente con su propia herramienta.** El modo actual elige entre SQL y manuales y no tiene
   dónde meter la telemetría. Hizo falta un grafo nuevo que elige, ejecuta y recién ahí contesta. Está
   aparte y apagado por defecto.
2. **La fuente y la fecha van en la respuesta.** Con historial alcanzaba con mostrar el SQL. Una medición
   sin equipo, hora y fuente no sirve: ahora la respuesta trae `data_sources` y `tool_calls`.
3. **La hora de la telemetría viaja en nanosegundos y como texto.** `timestamptz` guarda microsegundos.
   Con la hora sola, dos mediciones distintas del mismo microsegundo se confundirían.
4. **El modelo no escribe SQL sobre telemetría.** La herramienta recibe equipo, variable y período, y la
   consulta es fija. Es menos flexible, pero no puede pedir una tabla entera ni equivocarse de columna.
5. **Permisos más cerrados en la base.** PostgreSQL deja que cualquier rol cree tablas temporales y objetos
   grandes. El rol de solo lectura ya no puede. El validador tampoco deja pasar las funciones `lo_`.
6. **Falta un registro de equipos.** En la prueba con Gemini, el modelo aplicó a `equipo-10` los umbrales
   que el manual da para "motores, bombas y compresores", aunque nada dice qué tipo de máquina es. No
   inventó el número, pero supuso el tipo. No lo arregla un prompt: falta el dato. El registro iría en la
   plataforma, no en el núcleo, que no tiene que conocer tipos de máquina.

## No obliga a cambiar

- El modo actual: `graph.py` no se tocó y sus pruebas siguen pasando.
- El validador: se usa el mismo. Solo se amplió la lista de funciones prohibidas.
- La búsqueda en manuales, salvo que ahora también corre en una transacción de solo lectura.
- La constitución.

## Límites aceptados

- El resumen y las últimas mediciones se leen en dos consultas. Si entra un dato en el medio, puede haber
  una medición más en la lista que en la cantidad.
- El modelo tiende a pedir "hasta las 23:59:59", y con eso pierde el último segundo del día. `hasta` no se
  incluye; hay que decirlo mejor en la descripción de la herramienta (etapa 3).
- Con Gemini real se hicieron dos preguntas. Muestran que el recorrido funciona, no que conteste siempre bien.
- La prueba usa el simulador Modbus, no una máquina.
