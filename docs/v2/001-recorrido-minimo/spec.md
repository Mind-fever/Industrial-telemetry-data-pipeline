# 001. Recorrido mínimo

Primer paso para unir este pipeline con el [agente de IA](https://github.com/Mind-fever/telemetry-sql-agent). Fecha: 28/12/2026.

## Qué tiene que pasar

El dato de `modbus-01`, un equipo que la tesis ya simula, pasa por el adaptador, el núcleo y NATS, se
guarda en TimescaleDB y el agente responde sobre él con una herramienta de telemetría. La misma
herramienta se usa desde el grafo y desde un cliente MCP.

## Criterios y cómo se comprueban

Todos en `pruebas/recorrido_minimo/test_recorrido.py`, con un modelo simulado.

| # | Criterio | Comprobación |
|---|---|---|
| 1 | Una prueba levanta todo desde cero | La prueba borra sus volúmenes, levanta los contenedores y carga los manuales |
| 2 | Valor, unidad y hora en ns coinciden | Se compara lo que un observador vio en NATS con la base y con la herramienta, campo por campo |
| 3 | Repetir no duplica; 1 ns de diferencia son dos eventos | Se publica dos veces directo en NATS sin `Nats-Msg-Id`, así la que tiene que deduplicar es la base |
| 4 | Un corte de la base no pierde eventos | Conjunto visto por el observador = conjunto en la base |
| 5 | Sin datos en el período, el agente lo dice | Período anterior a la primera medición y equipo inexistente |
| 6 | El agente no puede escribir | Con el rol del agente y **sin** la transacción de solo lectura, cada escritura da error de permisos |
| 7 | Mismo resultado desde el grafo y desde MCP | Mismos parámetros, resultado idéntico |
| 8 | Medición y manual, con las dos citas | La respuesta trae una fuente de datos y una de documento |

## Valores del criterio 4, fijados antes de correr

- Carga: la nominal de `modbus-01`, 30 eventos por segundo.
- Corte: `stop` de TimescaleDB durante **60 segundos**, unos 1.800 eventos.
- Capacidad: el stream admite 64 MiB; 1.800 eventos ocupan menos de 1 MiB. Entra con margen.
- Plazo para ponerse al día: 60 segundos desde la orden de arrancar la base.

El ensayo largo, con 10 minutos de corte, es de la etapa 2.

## Afuera

Alarmas, calidad de datos, OPC UA, pantalla, máquinas nuevas y MQTT. La retención del stream sigue como
cola de trabajo: cambia cuando haya un segundo consumidor (las alarmas).
