# Escenario 3 de A12: saturación controlada, una corrida de corte de InfluxDB
# (docker compose stop) con TELEMETRIA y el buffer de los adaptadores
# reducidos al levantar el proyecto. Sirve para la prueba corta
# (prueba-a12-saturacion, 1 MiB, buffer 600, 120 s) y para la corrida real
# (ensayo-a12-saturacion, 4 MiB, buffer 3.600, 600 s). Lo lanza una tarea
# programada de Windows con la ventana visible (con la ventana oculta, el banco
# da unos 23 s).
# Antes de la corrida, banco-comparar.ps1 tiene que dar 16 s o menos en la
# variante; si no, no se corre. Este script se copia en la carpeta de la
# corrida. La bitácora va a -Bitacora, fuera del repositorio.
param(
    [Parameter(Mandatory)] [string]$Bitacora,
    [Parameter(Mandatory)] [string]$Proyecto,
    [Parameter(Mandatory)] [string]$Escenario,
    [Parameter(Mandatory)] [int]$SegundosCorte,
    [Parameter(Mandatory)] [long]$TelemetriaMaxBytes
)
$ErrorActionPreference = 'Continue'
$Host.UI.RawUI.WindowTitle = "A12 escenario 3 ($Proyecto) - NO CERRAR"
Set-Location 'C:\Repos\Industrial-telemetry-data-pipeline'
function Anotar([string]$t) { "$((Get-Date).ToString('HH:mm:ss')) $t" | Add-Content -LiteralPath $Bitacora -Encoding UTF8 }
Anotar "inicio: $Proyecto, $Escenario, corte $SegundosCorte s, TELEMETRIA $TelemetriaMaxBytes B"
$banco = @(& powershell.exe -NoProfile -File 'docs\validation\resilience-tests\2026-11-30_061734-medicion-etapas\banco-comparar.ps1' 2>&1 | ForEach-Object { "$_" })
$linea = @($banco | Where-Object { $_ -match '^variante:\s+([0-9.]+) s' })
if ($linea.Count -ne 1) { Anotar "el banco no dio la línea de la variante: $($banco -join ' | ')"; exit 1 }
$segundos = [double]::Parse(([regex]::Match($linea[0], '([0-9.]+) s')).Groups[1].Value, [Globalization.CultureInfo]::InvariantCulture)
Anotar "banco $($banco | Where-Object { $_ -match '^(repositorio|variante):' })"
if ($segundos -gt 16) { Anotar "banco de $segundos s, más de 16 s: no se corre"; exit 1 }

$salida = & docker compose -p $Proyecto start simulador-modbus simulador-mqtt 2>&1 | ForEach-Object { "$_" }
if ($LASTEXITCODE -ne 0) { Anotar "docker compose start falló: $salida"; exit 1 }
Start-Sleep -Seconds 5
$c = (.\scripts\nueva-corrida.ps1 -Base docs\validation\resilience-tests -Escenario $Escenario)
Copy-Item -LiteralPath $PSCommandPath -Destination (Join-Path $c 'escenario3.ps1')
Anotar "lanzada en $c"
& .\scripts\corrida-corte.ps1 -Carpeta $c -Proyecto $Proyecto -Modo detener -SegundosCorte $SegundosCorte -CapturarModbus -TelemetriaMaxBytes $TelemetriaMaxBytes *> (Join-Path $c 'salida-orquestador.txt')
$x = $LASTEXITCODE
Set-Content -LiteralPath (Join-Path $c 'codigo-orquestador.txt') -Value "codigo de salida de corrida-corte.ps1: $x" -Encoding UTF8
Anotar "terminó con código $x"
