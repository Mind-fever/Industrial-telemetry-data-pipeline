# Estructura de documentación del proyecto

Este directorio organiza la documentación del Trabajo Final según las fases y actividades que define el anteproyecto. Hay una carpeta por actividad, con nombre en inglés en kebab-case. En cada carpeta, el archivo Markdown es la fuente, y la versión en Word (y, salvo en A1, en PDF) se genera a partir de él y queda al lado.

```
docs/
├── plan/                                   # Anteproyecto (no se modifica)
│   └── Anteproyecto_TF_Martinez_Santiago.pdf
│
├── research/                               # Fase I: Investigación y Selección Tecnológica
│   ├── state-of-the-art/                   # A1 (.md y .docx)
│   ├── industrial-protocols/               # A2 (.md, .docx y .pdf)
│   └── technology-selections/              # A3 (.md, .docx y .pdf)
│
├── design/                                 # Fase II: Diseño Arquitectónico
│   ├── architecture/                       # A4 (.md, .docx, .pdf y la figura 4.5)
│   │   └── technical-test/                 # Prueba de viabilidad de los límites de recursos (A4, 4.7), con su README
│   ├── canonical-data-model/               # A5 (.md, .docx y .pdf)
│   └── diagrams/                           # A6 (.md, .docx, .pdf, los .mermaid y sus .png)
│
├── validation/                             # Fase IV: Validación Experimental y Documentación
│   ├── a10-herramientas/                   # A10, paso 4: verificación de los scripts y de las capacidades (no son ensayos formales)
│   ├── functional-tests/                   # A11 (.md, .docx, .pdf y README con el índice de la evidencia)
│   ├── resilience-tests/                   # A12 (.md, .docx, .pdf y README con el índice de la evidencia)
│   └── metrics-analysis/                   # A13 (.md, .docx, .pdf, figura y README con el índice de la evidencia)
│
└── desafios.md                             # Registro de desafíos y decisiones del trabajo
```

Cada corrida guarda su evidencia en una carpeta propia, `AAAA-MM-DD_HHMMSS-escenario`, creada con `scripts/nueva-corrida.ps1` (ver `scripts/README.md`), dentro de la carpeta de validación de su actividad.

## Correspondencia actividad, ubicación y capítulo del informe final

Los README del repositorio usan los códigos de actividad. En el informe final, cada actividad pasó a un capítulo o sección:

| Actividad | Fase | Ubicación | Informe final |
|---|---|---|---|
| A1: Revisión bibliográfica del estado del arte | I | `research/state-of-the-art/` | Capítulo 3 |
| A2: Relevamiento de protocolos industriales | I | `research/industrial-protocols/` | Sección 2.2 |
| A3: Evaluación comparativa y selección tecnológica | I | `research/technology-selections/` | Sección 2.3 |
| A4: Diseño conceptual de la arquitectura y pipeline | II | `design/architecture/` | Sección 9.1 |
| A5: Diseño del Modelo de Datos Canónico | II | `design/canonical-data-model/` | Sección 9.2 |
| A6: Diagramas de flujo y despliegue | II | `design/diagrams/` | Sección 9.3 |
| A7: Configuración del entorno contenerizado | III | `../docker-compose.yml` y `../deployments/` | Sección 9.4.1 |
| A8: Desarrollo de simuladores y adaptadores | III | `../cmd/simulador-*/` y `../cmd/adaptador-*/` | Sección 9.4.2 |
| A9: Implementación del procesador central | III | `../cmd/nucleo/` y `../config/mapeos/` | Sección 9.4.3 |
| A10: Integración de mensajería, persistencia y observabilidad | III | `../cmd/persistencia/`, `../deployments/grafana/` y `../scripts/` | Secciones 9.4.4 a 9.4.6 |
| A11: Pruebas funcionales e integración | IV | `validation/functional-tests/` | Sección 10.1 |
| A12: Ensayos de resiliencia e inyección de fallas | IV | `validation/resilience-tests/` | Sección 10.2 |
| A13: Análisis de métricas y resultados | IV | `validation/metrics-analysis/` | Sección 10.3 |
| A14: Elaboración del informe final | IV | Sin carpeta en el repositorio | Informe final |

`desafios.md` alimenta la sección 9.5 del informe final.

## Código e infraestructura

Las actividades A7 a A10 son de código e infraestructura y van fuera de `docs/`:

```
docker-compose.yml     # un solo archivo para todo el prototipo
Dockerfile             # imagen de los componentes propios y de los simuladores
go.mod                 # un solo módulo Go para los componentes propios
cmd/                   # un programa por componente: simuladores, adaptadores, núcleo y persistencia
internal/              # código compartido entre componentes: lectura, evento, envío y métricas
config/                # mapeos por fuente (mapeos/) y configuración de los adaptadores (adaptadores/)
deployments/           # configuración de NATS, Grafana y Mosquitto, y los tableros
scripts/               # scripts de medición
```

Hay un solo módulo Go porque los componentes comparten los tipos de la lectura y del evento. Las pruebas unitarias van al lado del código (`*_test.go`) y se corren con `go test ./...`.
