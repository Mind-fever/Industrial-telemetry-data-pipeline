# Crea la carpeta de una corrida (AAAA-MM-DD_HHMMSS-escenario) y escribe su
# ruta. Todos los scripts de la corrida reciben esa misma ruta con -Carpeta.
#
#   $c = .\scripts\nueva-corrida.ps1 -Base docs\validation\a10-herramientas -Escenario corte-10min
param(
    [Parameter(Mandatory)] [string]$Base,
    [Parameter(Mandatory)] [ValidatePattern('^[a-z0-9-]+$')] [string]$Escenario
)
. $PSScriptRoot\comun.ps1

$nombre = (Get-Date -Format 'yyyy-MM-dd_HHmmss') + '-' + $Escenario
$ruta = Join-Path $Base $nombre
if (Test-Path -LiteralPath $ruta) { throw "La carpeta $ruta ya existe" }
New-Item -ItemType Directory -Path $ruta | Out-Null
$ruta
