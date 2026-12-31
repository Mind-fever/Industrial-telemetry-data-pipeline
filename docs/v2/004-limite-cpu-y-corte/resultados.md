# 004. Resultados

> **Estructura sin resultados.** Todavía no se midió. Cada PENDIENTE se completa desde
> `ensayos/capacidad/resultados-004/tablas.md`, sin escribir una conclusión que la tabla no tenga.
> Al terminar no tiene que quedar ninguno.

Ensayos del PENDIENTE, con las reglas de la [spec](spec.md), fijadas antes de medir. Commit medido: PENDIENTE.
Corridas: PENDIENTE. Válidas: PENDIENTE. No valen: PENDIENTE. Con error del script: PENDIENTE. Cortadas: PENDIENTE.
La prueba corta no cuenta.

**En corto:**

1. Primer escalón que falla dos veces, y por qué: PENDIENTE.
2. En qué gasta CPU el núcleo: PENDIENTE.
3. Si la espera de 20 ms aguanta un corte de la base de 10 minutos: PENDIENTE.

Figura: PENDIENTE (`ensayos/capacidad/resultados-004/figura.png`).

## Qué se midió

- **Del núcleo en adelante.** Un generador manda las lecturas por HTTP directo al núcleo, sin los adaptadores.
- **Dónde:** una notebook x86 con Docker, enchufada y con InfluxDB como base. El generador corre en la misma notebook.
- **Qué cambia de la 003:** en las preguntas 1 y 2, el generador tiene hasta 256 peticiones a la vez, y no 64.

## El generador

| Carga | Demora del receptor | Atraso máx., primeros 20 s | Atraso máx., después | Reintentos | CPU de la notebook, mayor mediana de un minuto | Pasa |
|---|---|---|---|---|---|---|
| PENDIENTE | inmediata | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE |
| PENDIENTE | 30 ms | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE |

Carga máxima del ensayo: PENDIENTE.

La regla del atraso se cambió el 31/12/2026, después de ver una primera comprobación y antes de medir la pregunta 1. Con la anterior, la carga máxima daba 2.880 ev/s.
El motivo está en la [spec](spec.md#primero-el-generador-y-la-notebook), y esas corridas, en `ensayos/capacidad/resultados-004/generador-regla-anterior/`. No se cuentan acá.

## Pregunta 1. El primer límite

Núcleo con 0,50 de CPU; el resto, los límites de la tesis.

| ev/s | Corridas | Resultado | p95 | CPU del núcleo, de su cuota | Memoria de NATS, máx. |
|---|---|---|---|---|---|
| 2.400 (control) | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE |
| 2.800 | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE |
| 3.200 | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE |
| 4.000 | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE |
| 4.800 | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE |

- **Escalón que falló dos veces:** PENDIENTE.
- **Capacidad confirmada, 3 de 3:** PENDIENTE.
- **Escalones inestables:** PENDIENTE.
- **Límite de la notebook o tope de 5 h:** PENDIENTE.

### La causa

| Límite que se duplicó, solo | Corridas | Resultado |
|---|---|---|
| PENDIENTE | PENDIENTE | PENDIENTE |

Causa: PENDIENTE (probada, no identificada o sin probar).

## Pregunta 2. La CPU del núcleo

### Si se repite lo de la 003

Cuota llena en las cuatro combinaciones, con 256 lugares: PENDIENTE.
Si el perfil se usa para explicar la 003: PENDIENTE.

### En qué gasta

Parte de la CPU en cada grupo, en las 3 corridas.

| Cuota y carga | Recolector | Planificador | HTTP | JSON y transformación | NATS | Métricas y log | Otros | Perfil |
|---|---|---|---|---|---|---|---|---|
| 0,25 a 1.600 | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE |
| 0,25 a 2.400 | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE |
| 0,50 a 1.600 | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE |
| 0,50 a 2.400 | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE |
| 1,00 a 600 | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE |
| 1,00 a 2.400 | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE |

Cuánto altera tener el perfil prendido: PENDIENTE.

### Cuánto cuesta un evento, y si crece con la carga

Solo con la cuota sin llenar y las corridas sostenidas.

| Cuota y carga | µs de CPU por evento | Núcleos de CPU |
|---|---|---|
| 1,00 a 600 | PENDIENTE | PENDIENTE |
| 1,00 a 2.400 | PENDIENTE | PENDIENTE |

De 600 a 2.400: PENDIENTE veces. En proporción serían 4.

### La corrección

- **Carga que decide:** PENDIENTE.
- **Qué se cambió:** PENDIENTE, o nada.

| Corridas | µs de CPU por evento | p95 | Pérdidas |
|---|---|---|---|
| Antes | PENDIENTE | PENDIENTE | PENDIENTE |
| Después | PENDIENTE | PENDIENTE | PENDIENTE |

Se queda o se revierte: PENDIENTE.

## Pregunta 3. El corte de 10 minutos

A 60 ev/s y con los límites de la tesis.

| Espera | Corridas | Pérdidas | Duplicados | Entregas repetidas | Al día en | CPU antes | CPU durante | CPU después |
|---|---|---|---|---|---|---|---|---|
| 100 ms | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE |
| 20 ms | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE | PENDIENTE |

- **Si 20 ms aguanta el corte, según la regla:** PENDIENTE.
- **Si corresponde proponer 20 ms como valor por defecto:** PENDIENTE. El valor sigue en 100 ms hasta que Santiago decida.

## Las corridas que no cuentan

| Corrida | Qué pasó | Motivo |
|---|---|---|
| PENDIENTE | PENDIENTE | PENDIENTE |

## Qué no se puede concluir

PENDIENTE. Revisar por lo menos:

- que un contenedor frenado o con la cuota llena no prueba que ese sea el límite;
- que dos cargas (600 y 2.400) no muestran la forma de la curva;
- que una corrección de CPU no muestra que suba la capacidad: no se mide;
- que todo es de una sola notebook, con InfluxDB y sin los adaptadores.

## Lo que no se hizo

PENDIENTE. Partir de "Fuera de alcance" de la [spec](spec.md) y sumar lo que haya quedado sin medir.

## Cómo rehacer las tablas

No vuelve a medir: lee lo guardado.

```powershell
python ensayos/capacidad/informe_004.py
```
