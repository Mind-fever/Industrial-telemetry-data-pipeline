# Reprocesamiento de la prueba corta de la saturación (A12, escenario 3) con la
# regla de copias TCP de Registros-Modbus-De-Pcap (comun.ps1). Trabaja en una
# carpeta nueva con una copia de lo que necesitan decodificar-captura.ps1 y
# analizar-corte.ps1; la carpeta original no se toca.
# Cambia una sola línea de la copia de captura-adaptador-modbus.txt
# ("decodificacion: hecha ..." pasa a "pendiente"), porque
# decodificar-captura.ps1 exige una decodificación pendiente; el resto de ese
# archivo queda como lo dejó la captura y su estado efectivo pasa a ser el de
# decodificacion-adaptador-modbus.txt (Estado-Captura, comun.ps1).
# Necesita el InfluxDB de prueba-a12-saturacion arrancado (analizar-corte lo
# consulta). Se corre desde la raíz del repositorio.
param([Parameter(Mandatory)] [string]$Original)
$ErrorActionPreference = 'Stop'
Set-Location 'C:\Repos\Industrial-telemetry-data-pipeline'
. .\scripts\comun.ps1
$Original = (Resolve-Path -LiteralPath $Original).Path
$c = (.\scripts\nueva-corrida.ps1 -Base docs\validation\resilience-tests -Escenario reproceso-prueba-saturacion-copias-tcp)
$c = (Resolve-Path -LiteralPath $c).Path
Copy-Item -LiteralPath $PSCommandPath -Destination (Join-Path $c 'reprocesar-prueba.ps1')
$copiar = @('captura-adaptador-modbus.txt', 'captura-adaptador-modbus.pcap.gz', 'cierre-guardado.txt', 'contadores-inicio.csv', 'contadores-fin.csv',
    'corte.csv', 'esperadas.csv', 'hitos.csv', 'linea-de-tiempo.csv', 'persistencia-corrida.log', 'persistido.csv', 'porcentaje.txt')
$leeme = New-Object 'System.Collections.Generic.List[string]'
$leeme.Add("Reprocesamiento de $Original")
$leeme.Add("hecho: $(Hora)")
$leeme.Add("revisión: $(@(Ejecutar-Nativo { git rev-parse HEAD })[0]) (archivos con cambios sin commit: $(@(Ejecutar-Nativo { git status --porcelain }).Count))")
$leeme.Add('copias (SHA-256 igual al original):')
foreach ($n in $copiar) {
    Copy-Item -LiteralPath (Join-Path $Original $n) -Destination (Join-Path $c $n)
    $h1 = (Get-FileHash -Algorithm SHA256 -LiteralPath (Join-Path $Original $n)).Hash
    $h2 = (Get-FileHash -Algorithm SHA256 -LiteralPath (Join-Path $c $n)).Hash
    if ($h1 -cne $h2) { throw "La copia de $n no es igual al original" }
    $leeme.Add("  $n $h1")
}
$info = Join-Path $c 'captura-adaptador-modbus.txt'
$lineas = @(Get-Content -LiteralPath $info -Encoding UTF8)
$antes = @($lineas | Where-Object { $_.StartsWith('decodificacion: ') })
if ($antes.Count -ne 1) { throw 'captura-adaptador-modbus.txt no tiene una línea decodificacion:' }
$nueva = 'decodificacion: pendiente (reprocesamiento con la regla de copias TCP; la decodificación original y su resultado están en la carpeta original)'
$lineas = @($lineas | ForEach-Object { if ($_.StartsWith('decodificacion: ')) { $nueva } else { $_ } })
$lineas | Set-Content -LiteralPath $info -Encoding UTF8
$leeme.Add('línea cambiada en la copia de captura-adaptador-modbus.txt:')
$leeme.Add("  antes:   $($antes[0])")
$leeme.Add("  después: $nueva")

$salida = @(Ejecutar-Nativo { powershell.exe -NoProfile -File .\scripts\decodificar-captura.ps1 -Carpeta $c -Servicio adaptador-modbus })
$codigo = $LASTEXITCODE
$salida | Set-Content -LiteralPath (Join-Path $c 'proceso-decodificar-captura.txt') -Encoding UTF8
$leeme.Add("decodificar-captura.ps1 -Servicio adaptador-modbus: código $codigo")
if ($codigo -ne 0) { $leeme | Set-Content -LiteralPath (Join-Path $c 'LEEME.txt') -Encoding UTF8; throw "decodificar-captura falló ($codigo)" }

$salida = @(Ejecutar-Nativo { powershell.exe -NoProfile -File .\scripts\analizar-corte.ps1 -Carpeta $c -Proyecto prueba-a12-saturacion })
$codigo = $LASTEXITCODE
$salida | Set-Content -LiteralPath (Join-Path $c 'proceso-analizar-corte.txt') -Encoding UTF8
$leeme.Add("analizar-corte.ps1 -Proyecto prueba-a12-saturacion (solo con el InfluxDB del proyecto arrancado): código $codigo")
$leeme | Set-Content -LiteralPath (Join-Path $c 'LEEME.txt') -Encoding UTF8
"carpeta: $c"
"analizar-corte: código $codigo"
