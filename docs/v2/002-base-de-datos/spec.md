# 002. ¿Alcanza TimescaleDB?

**Las condiciones se fijaron antes de medir y no se cambiaron después.** TimescaleDB: tres corridas independientes de cada condición, con volúmenes nuevos.
InfluxDB: una, solo como referencia. Una condición se cumple solo si se cumple en las tres.

## Entorno

- Las dos bases con los límites de la tesis: 352 MiB de memoria, sin swap, y 0,5 de CPU.
- El resto con sus límites de siempre: NATS 192 MiB y 0,5; núcleo y persistencia, 32 MiB y 0,25 cada uno.
- Stream de 64 MiB. Configuración de PostgreSQL: la que calcula la imagen para esos límites, sin ajustes.
- Durante una medición no corre nada más: ni compilaciones, ni pruebas, ni entrenamientos.

## La carga

`cmd/generador-carga` manda lecturas por HTTP a `POST /lecturas` del núcleo, el mismo punto para las dos
bases. Cada serie mide una vez por segundo, como en la tesis; diez veces la carga son 600 series.

**Se mide:** núcleo, NATS, persistencia y base. **Queda sin medir:** los simuladores, Mosquitto, los
adaptadores Modbus y MQTT y su buffer. Los simuladores no llegan a 600 eventos por segundo. Las series del
generador son más que las de la tesis (600 contra 60), que para una base es un caso más exigente.

## Condiciones y cómo se decide cada una

1. **600 eventos por segundo durante 15 minutos.** Se cumple si:
   - los 540.000 eventos están en la base, con su hora en nanosegundos y su valor, sin faltantes ni sobrantes;
   - la cola no crece de forma sostenida: la mediana de los últimos 5 minutos no supera a la de los
     primeros 5 en más de 600 mensajes (un segundo de carga);
   - el generador pudo mantener la carga: su atraso máximo es menor que 5 segundos. Si se atrasó y
     además hubo reintentos o creció la cola, el que no aguantó fue el sistema y la condición no se cumple.
     Si se atrasó sin nada de eso, la corrida es inválida: se repite y se guarda igual.
2. **Corte de 10 minutos con carga nominal, 60 por segundo.** Dos minutos normales, `stop` de la base
   durante 10 minutos, `start`, y la carga sigue 4 minutos más. Si no se puso al día en ese tiempo, se
   sigue mirando hasta los 10 minutos. Se cumple si no falta ni sobra ningún evento y la cola vuelve a 60
   mensajes o menos antes de 10 minutos desde la orden de arrancar.
3. **Resumir un día con 30 días guardados.** Un equipo con tres variables a una medición por segundo: 7,8
   millones de filas. Se cargan directo en la base, sin pasar por el sistema, porque acá se mide la
   consulta; durante la carga se levanta el límite de CPU y se vuelve a poner antes de medir. En TimescaleDB
   se corre `vacuum (analyze)`, que en 30 días de uso ya habría hecho autovacuum. Después se
   reinicia la base y se hacen 100 consultas de un día y una variable al azar, con semilla fija. La
   consulta es la de la herramienta del agente (cantidad, mínimo, máximo, promedio, unidad y fuentes) e
   incluye abrir la conexión. Se cumple si el percentil 95 es menor que 1 segundo.
4. **Convive con pgvector y la licencia lo permite.** Las dos extensiones en la misma base, con una búsqueda
   de vectores hecha durante la carga de la condición 1. Prueba que conviven, no el rendimiento de la
   búsqueda: son 200 vectores sin índice. La licencia se lee en su fuente.

En todas se informa si algún contenedor se quedó sin memoria.

## Antes de las corridas

Una prueba corta (menos de un minuto) comprueba que los scripts funcionan. No cuenta como corrida.
