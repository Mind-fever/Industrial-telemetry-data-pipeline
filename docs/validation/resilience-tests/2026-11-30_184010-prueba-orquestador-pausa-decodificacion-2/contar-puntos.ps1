# Herramienta de esta prueba del orquestador (no es un script del repositorio):
# cuenta los puntos de la medición telemetria por fuente en InfluxDB
# (127.0.0.1:8086) y guarda la respuesta cruda. Se corre antes de detener el
# ensayo y después de arrancar solo InfluxDB, para comprobar que no se generó
# telemetría nueva entre las dos.
#
#   .\contar-puntos.ps1 -Momento antes-de-detener
param([Parameter(Mandatory)] [ValidatePattern('\A[a-z-]+\z')] [string]$Momento)
. (Join-Path $PSScriptRoot '..\..\..\..\scripts\comun.ps1')
$ruta = Archivo $PSScriptRoot "puntos-$Momento.txt"
$r = Consultar-Influx-Guardando 'SELECT count(valor) FROM telemetria GROUP BY fuente' (Join-Path $PSScriptRoot "puntos-$Momento.json.gz")
$lineas = @("momento: $Momento", "hora: $(Hora)", 'consulta: SELECT count(valor) FROM telemetria GROUP BY fuente')
foreach ($s in $r.series) { $lineas += "$($s.tags.fuente): $($s.values[0][1]) puntos" }
$lineas | Set-Content -LiteralPath $ruta -Encoding UTF8
$lineas
