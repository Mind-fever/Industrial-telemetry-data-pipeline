# Lanzador del escenario 1 de A12 (detención de InfluxDB de 60 min). Lo corre
# una tarea programada de Windows (A12-escenario1), así la corrida no depende
# de ninguna ventana ni de la sesión. Guarda el código de salida del
# orquestador en codigo-orquestador.txt, en esta misma carpeta.
$ErrorActionPreference = 'Continue'
$carpeta = $PSScriptRoot
Set-Location 'C:\Repos\Industrial-telemetry-data-pipeline'
"inicio del lanzador: $((Get-Date).ToString('yyyy-MM-ddTHH:mm:ss.fffzzz'))" | Set-Content -LiteralPath (Join-Path $carpeta 'lanzador.txt') -Encoding UTF8
& .\scripts\corrida-corte.ps1 -Carpeta $carpeta -Proyecto ensayo-a12 -Modo detener -SegundosCorte 3600 -PlazoHitosSegundos 900 *> (Join-Path $carpeta 'salida-orquestador.txt')
$x = $LASTEXITCODE
Set-Content -LiteralPath (Join-Path $carpeta 'codigo-orquestador.txt') -Value "codigo de salida de corrida-corte.ps1: $x" -Encoding UTF8
"fin del lanzador: $((Get-Date).ToString('yyyy-MM-ddTHH:mm:ss.fffzzz'))" | Add-Content -LiteralPath (Join-Path $carpeta 'lanzador.txt') -Encoding UTF8
