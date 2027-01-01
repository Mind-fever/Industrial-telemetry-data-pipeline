# Prueba del recorrido mínimo

Necesita Docker y una copia del repositorio del [agente](https://github.com/Mind-fever/telemetry-sql-agent), con su entorno de Python instalado. `AGENTE_DIR` es la ruta a esa copia.
No usa la API de Gemini. Levanta el proyecto `prueba-recorrido`, en los puertos 25432, 28222 y 28090, y al
terminar lo borra. Con `CONSERVAR=true` lo deja levantado.

```powershell
$env:AGENTE_DIR = "..\telemetry-sql-agent"
& "$env:AGENTE_DIR\.venv\Scripts\python.exe" -m pytest pruebas\recorrido_minimo -v -s
```

El modelo simulado completa los campos que pide el agente, así que depende de su versión. Pasa con el
commit `3725524` de la rama `003-modo-herramientas`. Si el agente agrega un campo obligatorio, hay que sumarlo acá.
