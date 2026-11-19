# Estructura de documentación del proyecto

Este directorio organiza la documentación del Trabajo Final según las fases y actividades
que define el anteproyecto. Hay una carpeta por actividad, con nombre en inglés en kebab-case.
En cada carpeta, el archivo Markdown es la fuente y el .docx se genera a partir de él y queda al lado.

```
docs/
├── plan/                                   # Anteproyecto (no se modifica)
│   └── Anteproyecto_TF_Martinez_Santiago.pdf
│
├── research/                               # Fase I: Investigación y Selección Tecnológica (cerrada)
│   ├── state-of-the-art/                   # A1
│   │   ├── state-of-the-art.md
│   │   └── A1_Estado_del_Arte_Martinez.docx
│   ├── industrial-protocols/               # A2
│   │   ├── industrial-protocols.md
│   │   ├── A2_Protocolos_Industriales_Martinez.docx
│   │   └── A2_Protocolos_Industriales_Martinez.pdf
│   └── technology-selections/              # A3
│       ├── technology-selections.md
│       ├── A3_Stack_Tecnologico_Martinez.docx
│       └── A3_Stack_Tecnologico_Martinez.pdf
│
├── design/                                 # Fase II: Diseño Arquitectónico
│   ├── architecture/                       # A4
│   │   └── architecture.md
│   ├── canonical-data-model/               # A5
│   │   └── canonical-data-model.md
│   └── diagrams/                           # A6
│       └── diagrams.md (+ archivos .mermaid)
│
├── validation/                             # Fase IV: Validación Experimental y Documentación
│   ├── a10-herramientas/                   # A10, paso 4: verificación de los scripts y de las capacidades (no son ensayos formales)
│   ├── functional-tests/                   # A11
│   ├── resilience-tests/                   # A12
│   └── metrics-analysis/                   # A13
│
├── report/                                 # A14: informe final
│
└── desafios.md                             # Registro de desafíos y decisiones del trabajo
```

Cada corrida guarda su evidencia en una carpeta propia, `AAAA-MM-DD_HHMMSS-escenario`, creada con `scripts/nueva-corrida.ps1` (ver `scripts/README.md`). Las carpetas de la Fase IV y del informe final todavía no existen: cada una se crea
al empezar su actividad (git no versiona carpetas vacías). Las rutas de arriba son las acordadas.

## Correspondencia actividad, fase y ubicación

| Actividad | Fase | Ubicación |
|---|---|---|
| A1: Revisión bibliográfica del estado del arte | I | `research/state-of-the-art/state-of-the-art.md` |
| A2: Relevamiento de protocolos industriales | I | `research/industrial-protocols/industrial-protocols.md` |
| A3: Evaluación comparativa y selección tecnológica | I | `research/technology-selections/technology-selections.md` |
| A4: Diseño conceptual de la arquitectura y pipeline | II | `design/architecture/architecture.md` |
| A5: Diseño del Modelo de Datos Canónico | II | `design/canonical-data-model/canonical-data-model.md` |
| A6: Diagramas de flujo y despliegue | II | `design/diagrams/diagrams.md` (+ archivos .mermaid) |
| A7: Configuración del entorno contenerizado | III | `../docker-compose.yml` y `../deployments/` (con su README) |
| A8: Desarrollo de simuladores y adaptadores | III | `../cmd/simulador-*/` y `../cmd/adaptador-*/` |
| A9: Implementación del procesador central | III | `../cmd/nucleo/` y `../config/mapeos/` |
| A10: Integración de mensajería, persistencia y observabilidad | III | `../cmd/persistencia/` y `../deployments/grafana/` |
| A11: Pruebas funcionales e integración | IV | `validation/functional-tests/` |
| A12: Ensayos de resiliencia e inyección de fallas | IV | `validation/resilience-tests/` |
| A13: Análisis de métricas y resultados | IV | `validation/metrics-analysis/` |
| A14: Elaboración del informe final | IV | `report/` |

Las actividades A7 a A10 son de código e infraestructura y van fuera de `docs/`, con esta estructura
(definida en A7; cada carpeta se crea al llegar su actividad):

```
docker-compose.yml     # un solo archivo para todo el prototipo (A7 lo crea, A8 a A10 suman servicios)
go.mod                 # un solo módulo Go para los componentes propios (desde A8)
cmd/                   # un programa por componente: simuladores y adaptadores (A8), núcleo (A9), persistencia (A10)
internal/              # código compartido entre componentes, como la lectura y el evento de A5
config/mapeos/         # un archivo de mapeo por fuente (A9)
deployments/           # configuración de NATS, InfluxDB, Grafana y Mosquitto (A7); tableros (A10)
```

Hay un solo módulo Go porque los componentes comparten los tipos de la lectura y del evento. Las pruebas
unitarias van al lado del código (`*_test.go`) y se corren con `go test ./...`.

La numeración de actividades (A1, A2, ...) es la misma usada en el tablero Kanban del proyecto
(GitHub Projects), lo que permite rastrear cada archivo hasta su tarjeta correspondiente.
