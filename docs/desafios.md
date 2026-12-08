# Desafíos y decisiones

Registro de los problemas reales que encontré durante el trabajo y de cómo los resolví. Cada entrada remite a la evidencia en el repositorio. Las entradas van en orden de actividad.

### El tramo adaptador-núcleo va por HTTP, no por NATS (A4)

- **Problema:** tenía NATS en el stack y lo más cómodo era usarlo también entre los adaptadores y el núcleo.
- **Opciones:** publicar las lecturas crudas en NATS, o mandarlas al núcleo por HTTP y dejar NATS después del núcleo.
- **Decisión:** elegí HTTP, porque el anteproyecto (VIII.A) ubica la mensajería después del procesador central. Así, por el bus solo viajan eventos canónicos y nunca lecturas crudas. El precio es que el adaptador necesita su propio buffer en memoria para cuando el núcleo no responde.
- **Verificación:** `docs/design/architecture/architecture.md`, 4.4 y 4.6.

### Confirmar después de escribir no alcanza si confío en el timeout (A4)

- **Problema:** el módulo de persistencia confirma cada mensaje recién cuando InfluxDB responde bien. Mi idea era que, si el timeout del cliente HTTP era menor que la espera de confirmación de NATS, una reentrega nunca se iba a superponer con una escritura en curso.
- **Opciones:** confiar en esa regla de tiempos, o hacer que una escritura repetida no cambie el resultado.
- **Decisión:** el timeout quedó como medida práctica y la garantía pasó a ser la idempotencia. Una revisión del código de InfluxDB 1.13.2 mostró que la escritura no recibe el contexto de la petición, así que cortar el cliente no cancela una escritura que la base ya recibió. Como InfluxDB sobrescribe el punto que repite medición, etiquetas y timestamp, una reentrega cae sobre el mismo punto.
- **Verificación:** `services/httpd/handler.go` de InfluxDB 1.13.2, la FAQ de duplicados de InfluxDB ([42] en A4, 4.6) y la revisión externa del 16/11/2026.

### La identidad del evento sostiene la deduplicación (A5)

- **Problema:** con entrega "al menos una vez", el mismo evento puede llegar dos veces, a NATS y a la base. Tenía que poder reconocer una copia como el mismo dato.
- **Opciones:** generar un identificador nuevo en cada paso, o derivarlo de los datos del propio evento.
- **Decisión:** la identidad es la fuente, el activo, la variable y el timestamp, y ninguno de los cuatro cambia después del núcleo. Con eso armo el identificador de deduplicación de JetStream y coincide con lo que identifica un punto en InfluxDB. La prueba técnica unía los campos con un guion, pero los nombres admiten guion y eso volvía ambiguo el identificador: para la Fase III anoté un separador que no pertenezca al alfabeto de los nombres.
- **Verificación:** `docs/design/canonical-data-model/canonical-data-model.md`, 5.3 y 5.5; `technical-test/loadgen/main.go`, línea 198.

### El timestamp es un entero y nunca pasa por float64 (A5)

- **Problema:** el timestamp se guarda en nanosegundos Unix, un número de 19 cifras. Un float64 representa enteros exactos solo hasta 2^53, unas 16 cifras.
- **Opciones:** decodificar el JSON con los tipos por defecto de Go (los números pasan por float64) o leer el timestamp como entero desde la entrada.
- **Decisión:** lo leo como entero (`json.Number` en Go). En el ejemplo MQTT de A5 (16/11/2026 12:00:00,25 UTC), pasarlo por float64 lo corre 128 ns. Y un timestamp corrido deja de coincidir con su copia, con lo que rompe la deduplicación de la entrada anterior.
- **Verificación:** el valor `1794830400250000000`, convertido a float64 y de vuelta a entero, da 128 ns de diferencia. El timestamp exacto del ejemplo lo comprueba `TestNoRespondeAntesDelPubAck`, y `TestTimestampExacto` comprueba que el núcleo conserva el entero que recibe (`cmd/nucleo/servidor_test.go`).

### La prueba de A4 no fijó el límite de swap (A4 y A7)

- **Problema:** al preparar el Compose de A7 encontré que Docker, si se fija la memoria y no el swap, deja usar tanto swap como memoria cuando el host tiene swap. La prueba de A4 no fijó ni registró ese límite.
- **Opciones:** dar la prueba por buena tal como está o dejar el swap explícito de acá en adelante.
- **Decisión:** en A7 igualé el límite de swap al de memoria, así un contenedor que se pasa se corta en lugar de seguir sobre el disco. No afirmo que la prueba de A4 haya usado swap, solo que no permite asegurar lo contrario: lo anoté para el informe, y A13 mide con el swap deshabilitado.
- **Verificación:** documentación de Docker sobre límites de recursos, `technical-test/corrida5/limites.txt` y la verificación 2 de `deployments/README.md`.

### La red "interna cerrada" no se pudo cerrar del todo (A7)

- **Problema:** el anteproyecto (VIII.A) pide "una red lógica interna cerrada", y la red de Docker por defecto deja salir a los contenedores.
- **Opciones:** marcar la red con `internal: true`, armar dos redes, o dejar una sola red y publicar los puertos solo en 127.0.0.1.
- **Decisión:** probé `internal: true`. La red quedó con Internal=true, pero desde la estación dejaron de responder Grafana, el monitoreo de NATS e InfluxDB. Volví a una sola red con los puertos solo en 127.0.0.1, e interpreté "cerrada" como sin acceso entrante desde fuera de la estación. Es una decisión de alcance: no armé dos redes para no sumar complejidad.
- **Verificación:** prueba del 17/11/2026 con `docker network inspect` y curl a los tres puertos; `docker-compose.yml`.

### Un 404 no puede vaciar el buffer del adaptador (A8)

- **Problema:** el adaptador tiene que saber qué respuestas del núcleo significan "esta lectura no sirve" y cuáles "probá de nuevo". Si clasifica mal, un error de configuración (una ruta equivocada) haría que descarte datos buenos.
- **Opciones:** tratar todo 4xx como rechazo definitivo, o reservar el rechazo definitivo para un solo código y reintentar todo lo demás. Primero se propuso la primera opción, y la revisión mostró que un 404 por una ruta equivocada descartaría lecturas válidas. Se corrigió antes de implementarlo.
- **Decisión:** solo el 422 es rechazo definitivo y solo el 204 es aceptación. Cualquier otra respuesta se conserva y se reintenta, incluidos un 404 y una redirección, que el cliente no sigue. Un 404 no dice nada de la lectura, sino de la configuración: si vaciara el buffer, un error de despliegue descartaría datos válidos hasta que alguien corrigiera el despliegue, contándolos como rechazados aunque el problema fuera la configuración y no la lectura. El 404 queda registrado en el log una vez, como error de configuración.
- **Verificación:** `internal/envio/envio.go` y sus pruebas (`TestRuta404NoEsRechazo`, `TestRedireccionNoSeSigue` y los casos 204, 422 y 503); la redirección salió de la revisión externa del 18/11/2026.

### time.Parse de Go acepta timestamps que RFC 3339 no admite (A8)

- **Problema:** A5 fijó que el adaptador MQTT acepta el timestamp en RFC 3339 con zona horaria y como máximo nueve decimales, y que uno inválido rechaza todo el payload. Al probar los casos límite apareció que `time.Parse` de Go acepta en silencio formas que RFC 3339 no admite: más de nueve decimales (los trunca), la coma como separador decimal, zonas como +24:00 o +03:60 y años fuera del rango de nanosegundos de 64 bits.
- **Opciones:** confiar en `time.Parse` y aceptar el truncado, o validar la forma antes y rechazar lo que no corresponde.
- **Decisión:** el adaptador valida la forma con una expresión regular (punto decimal, hasta nueve decimales, zona Z o ±hh:mm con hora de 00 a 23 y minutos de 00 a 59) y el rango de 64 bits, y deja a `time.Parse` solo la validación del calendario. Truncar no es inocuo: dos mediciones que difieren en el décimo decimal caerían en el mismo instante y una pisaría a la otra. Los diez decimales y el año 2300 aparecieron en las pruebas de la implementación; la coma y las zonas fuera de rango salieron de la revisión externa del 18/11/2026.
- **Verificación:** `cmd/adaptador-mqtt/payload.go` (`formaRFC3339`, `leerRFC3339`) y la prueba `TestRFC3339FueraDeLoAdmitido`, que espera cero lecturas y todos los campos rechazados en cada caso.

### La publicación en NATS no respetaba su tiempo máximo con NATS caído (A9)

- **Problema:** el núcleo espera la confirmación de JetStream como máximo 1 s, para responder 503 antes de que venzan los 2 s del adaptador. Al detener NATS en la verificación, una petición tardó 8 s y el cliente se quedó sin respuesta. En nats.go v1.47.0, mientras el cliente intenta reconectar, retiene su mutex durante cada intento de conexión, y la publicación (y también `IsConnected`) espera ese mutex sin mirar el tiempo máximo.
- **Opciones:** publicar en una gorrutina aparte y abandonarla al vencer el tiempo, lo que deja publicaciones que pueden salir después de responder 503, o que el núcleo lleve su propio estado de la conexión con los avisos de desconexión y reconexión de nats.go y no publique mientras está desconectado.
- **Decisión:** la segunda, porque el 503 queda con un significado claro ("no salió") y no hay publicaciones sueltas. Queda un margen: una publicación que empieza justo antes del aviso puede esperar hasta que termine el intento de conexión, y el adaptador la reintenta al vencer sus 2 s.
- **Verificación:** `cmd/nucleo/publicador.go` (`conectado`) y `main.go`; verificación 5 de `cmd/nucleo/README.md` (503 en menos de medio segundo con NATS detenido, 204 después de reconectar).

### La primera conexión con NATS bloqueaba al adaptador (A10)

- **Problema:** los adaptadores publican sus métricas directo en NATS y tienen que adquirir aunque NATS no esté. Con `RetryOnFailedConnect`, nats.go reintenta la conexión en segundo plano, pero el primer intento de `nats.Connect` es sincrónico: con NATS detenido tardó unos 10 s en volver, y durante ese tiempo el adaptador no adquiría.
- **Opciones:** acortar el tiempo de conexión, que achica la espera pero no la elimina, o abrir la conexión en otra rutina y que el adaptador arranque sin esperarla.
- **Decisión:** la segunda, porque la adquisición no depende de la mensajería de métricas. Hasta que la conexión existe, cada muestra se cuenta como no publicada.
- **Verificación:** `internal/metricas/metricas.go` (`ConectarEnSegundoPlano`) y la prueba `TestConectarEnSegundoPlanoNoEspera`; en la segunda corrida de la verificación 11 de `cmd/persistencia/README.md`, el adaptador registró su arranque en el mismo segundo del reinicio y adquirió con NATS caído.

### Retransmisiones TCP que invalidaban la captura Modbus (A12)

- **Problema:** en la prueba corta de la saturación, la captura de la red del adaptador Modbus quedó INCONCLUSO por 15 "datos que no son Modbus/TCP", aunque los dos balances cerraban. Con tshark comprobé que eran retransmisiones TCP de un pedido que el adaptador mandó cuando el simulador ya estaba detenido.
- **Opciones:** correr la corrida real así y explicar la etiqueta en cada corrida, o ajustar el decodificador para reconocer esas copias sin dejar de marcar como problema lo que no se puede explicar.
- **Decisión:** ajusté el decodificador, porque con la etiqueta en todas las corridas no se distinguiría un problema real de la captura. Una trama se cuenta aparte solo si coincide en conexión, dirección, secuencia y contenido con un pedido original capturado como una única unidad Modbus/TCP completa. La hora no alcanza, y cualquier otro dato sigue siendo un problema.
- **Verificación:** agregué pruebas de regresión. Al reprocesar el mismo pcap, las 15 copias quedaron identificadas aparte, el análisis dio `observado` y los dos balances conservaron sus valores (`docs/validation/resilience-tests/2026-12-02_024803-reproceso-prueba-saturacion-copias-tcp`; regla en `Registros-Modbus-De-Pcap`, `scripts/comun.ps1`).
