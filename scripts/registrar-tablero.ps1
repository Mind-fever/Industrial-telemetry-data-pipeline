# Registra cuándo se abrió y se cerró el tablero de Grafana durante una corrida
# de A12. El tablero se abre solo para las tres capturas (antes, a mitad del
# corte y después del último hito): con el tablero abierto, Grafana consulta
# InfluxDB cada 10 s, y esa carga no la genera el pipeline. configuracion-
# efectiva.ps1 registra la corrida con -Tablero cerrado, y este archivo dice
# exactamente cuándo dejó de estarlo.
#
# Archivo: tablero.csv, una fila por evento (hora, captura, evento, archivo de
# la imagen). Es el único archivo de la corrida al que se le agregan filas
# en varias llamadas: una apertura sin su cierre queda a la vista.
#
#   .\scripts\registrar-tablero.ps1 -Carpeta $c -Captura durante -Evento apertura
#   .\scripts\registrar-tablero.ps1 -Carpeta $c -Captura durante -Evento cierre -Imagen tablero-durante.png
param(
    [Parameter(Mandatory)] [string]$Carpeta,
    [Parameter(Mandatory)] [ValidateSet('antes', 'durante', 'despues')] [string]$Captura,
    [Parameter(Mandatory)] [ValidateSet('apertura', 'cierre')] [string]$Evento,
    [string]$Imagen = ''
)
. $PSScriptRoot\comun.ps1
Comprobar-Carpeta $Carpeta
$ruta = Join-Path $Carpeta 'tablero.csv'
$previos = @()
if (Test-Path -LiteralPath $ruta) { $previos = @(Import-Csv -LiteralPath $ruta -Encoding UTF8 | Where-Object { $_.captura -ceq $Captura }) }
if (@($previos | Where-Object { $_.evento -ceq $Evento }).Count -gt 0) { throw "La captura $Captura ya tiene su $Evento en tablero.csv" }
if ($Evento -eq 'cierre' -and @($previos | Where-Object { $_.evento -ceq 'apertura' }).Count -eq 0) { throw "La captura $Captura no tiene apertura registrada" }
if ($Imagen -and -not (Test-Path -LiteralPath (Join-Path $Carpeta $Imagen))) { throw "La imagen $Imagen no está en la carpeta de la corrida" }
$hora = Hora
[pscustomobject]@{ hora = $hora; captura = $Captura; evento = $Evento; imagen = $Imagen } |
    Export-Csv -LiteralPath $ruta -Append -NoTypeInformation -Encoding UTF8
"Tablero: $Captura, $Evento a las $hora"
