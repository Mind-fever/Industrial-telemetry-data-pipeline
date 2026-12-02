# Escenario 2 de A12: tres corridas de docker pause de InfluxDB de 10 min en
# ensayo-a12, sobre el mismo despliegue que el escenario 1, una carpeta por
# corrida. Lo lanza una tarea programada de Windows (A12-escenario2), con la
# ventana visible: con la ventana oculta, el banco da unos 23 s.
# Antes de cada corrida:
#   - control: banco-comparar.ps1 (docs/validation/resilience-tests/
#     2026-11-30_061734-medicion-etapas) tiene que dar 16 s o menos en la
#     variante; si no, no se corre y la serie se detiene;
#   - se arrancan los simuladores, que la corrida anterior dejó detenidos.
# Se detiene si una corrida no termina con código 0 (2 es INCONCLUSO) o si
# muestrear-recursos.ps1 informó algún evento OOM. Este script se copia en la
# carpeta de cada corrida. La bitácora (con los tiempos del banco) va a
# -Bitacora, fuera del repositorio.
param([Parameter(Mandatory)] [string]$Bitacora)
$ErrorActionPreference = 'Continue'
$Host.UI.RawUI.WindowTitle = 'A12 escenario 2 - NO CERRAR'
Set-Location 'C:\Repos\Industrial-telemetry-data-pipeline'
function Anotar([string]$t) { "$((Get-Date).ToString('HH:mm:ss')) $t" | Add-Content -LiteralPath $Bitacora -Encoding UTF8 }
Anotar 'inicio de la serie'
for ($i = 1; $i -le 3; $i++) {
    $banco = @(& powershell.exe -NoProfile -File 'docs\validation\resilience-tests\2026-11-30_061734-medicion-etapas\banco-comparar.ps1' 2>&1 | ForEach-Object { "$_" })
    $linea = @($banco | Where-Object { $_ -match '^variante:\s+([0-9.]+) s' })
    if ($linea.Count -ne 1) { Anotar "corrida ${i}: el banco no dio la línea de la variante: $($banco -join ' | ')"; exit 1 }
    $segundos = [double]::Parse(([regex]::Match($linea[0], '([0-9.]+) s')).Groups[1].Value, [Globalization.CultureInfo]::InvariantCulture)
    Anotar "corrida ${i}: banco $($banco | Where-Object { $_ -match '^(repositorio|variante):' })"
    if ($segundos -gt 16) { Anotar "corrida ${i}: banco de $segundos s, más de 16 s: no se corre"; exit 1 }

    $salida = & docker compose -p ensayo-a12 start simulador-modbus simulador-mqtt 2>&1 | ForEach-Object { "$_" }
    if ($LASTEXITCODE -ne 0) { Anotar "corrida ${i}: docker compose start falló: $salida"; exit 1 }
    Start-Sleep -Seconds 5
    $c = (.\scripts\nueva-corrida.ps1 -Base docs\validation\resilience-tests -Escenario "escenario2-pausa-10min-corrida-$i")
    Copy-Item -LiteralPath $PSCommandPath -Destination (Join-Path $c 'escenario2.ps1')
    Anotar "corrida ${i}: lanzada en $c"
    & .\scripts\corrida-corte.ps1 -Carpeta $c -Proyecto ensayo-a12 -Modo pausar -SegundosCorte 600 *> (Join-Path $c 'salida-orquestador.txt')
    $x = $LASTEXITCODE
    Set-Content -LiteralPath (Join-Path $c 'codigo-orquestador.txt') -Value "codigo de salida de corrida-corte.ps1: $x" -Encoding UTF8
    Anotar "corrida ${i}: terminó con código $x"
    if ($x -ne 0) { Anotar "corrida ${i}: código $x, la serie se detiene"; exit 1 }
    $oom = @(Get-Content -LiteralPath (Join-Path $c 'cobertura-oom.txt') -Encoding UTF8 -ErrorAction SilentlyContinue | Where-Object { $_ -match 'Eventos oom: (\d+)' })
    if ($oom.Count -ne 1 -or $oom[0] -notmatch 'Eventos oom: 0 ') { Anotar "corrida ${i}: OOM o cobertura sin observar ($($oom -join ' ')), la serie se detiene"; exit 1 }
}
Anotar 'las tres corridas terminaron'
