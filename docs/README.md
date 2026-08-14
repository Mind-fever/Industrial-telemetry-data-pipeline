# Estructura de documentación del proyecto

Este directorio organiza la documentación del Trabajo Final siguiendo las fases y actividades
definidas en la Metodología. Cada archivo corresponde a un entregable de actividad específico.

```
docs/
├── research/                      # Fase I — Investigación y Selección Tecnológica
│   ├── state-of-the-art/
│   │   └── a1-revision-bibliografica.md       # A1 — Antecedentes y brecha
│   ├── industrial-protocols/
│   │   └── a2-protocolos-industriales.md      # A2 — Relevamiento de protocolos
│   └── technology-selections/
│       └── a3-seleccion-stack.md              # A3 — Selección del stack tecnológico
│
├── architecture/                  # Fase II — Diseño Arquitectónico
│   ├── a4-diseno-arquitectura.md              # A4 — Arquitectura lógica y pipeline
│   └── a5-modelo-datos-canonico.md            # A5 — Modelo de Datos Canónico
│
└── diagramas/                     # Fase II — Diseño Arquitectónico (cont.)
    ├── a6-diagramas.md                        # A6 — Texto y tabla de mapeo
    ├── a6-1-flujo-datos.mermaid               # Diagrama de flujo de datos
    ├── a6-2-arquitectura-logica.mermaid       # Diagrama de arquitectura lógica
    └── a6-3-diagrama-despliegue.mermaid       # Diagrama de despliegue
```

## Correspondencia actividad → fase

| Actividad | Fase | Ubicación |
|---|---|---|
| A1 — Revisión bibliográfica del estado del arte | I | `research/state-of-the-art/` |
| A2 — Relevamiento de protocolos industriales | I | `research/industrial-protocols/` |
| A3 — Selección del stack tecnológico | I | `research/technology-selections/` |
| A4 — Diseño de arquitectura lógica | II | `architecture/` |
| A5 — Modelo de Datos Canónico | II | `architecture/` |
| A6 — Diagramas de flujo y despliegue | II | `diagramas/` |
| A7-A10 — Implementación del prototipo | III | `src/`, `deployments/` |
| A11-A14 — Validación experimental e informe final | IV | *(a definir)* |

La numeración de actividades (A1, A2, ...) es la misma usada en el tablero Kanban del proyecto
(GitHub Projects), lo que permite rastrear cada archivo hasta su tarjeta correspondiente.