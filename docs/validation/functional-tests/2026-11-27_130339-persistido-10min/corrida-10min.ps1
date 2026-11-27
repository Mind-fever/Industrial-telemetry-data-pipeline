# Corrida de 10 minutos del paso 4 de A11: porcentaje de mensajes
# correctamente persistidos con las dos fuentes en operación normal (VII.B).
# Se guarda junto a la evidencia porque es como se hizo esta corrida; usa los
# scripts del paso 1 (scripts/, commit 2c47235) y sigue el procedimiento de
# cierre de scripts/README.md, "Cómo se cierra una corrida de A11 (paso 4)".
#
# Pasos, cada uno con su hora en bitacora.txt:
#   1. configuración efectiva y contadores al inicio;
#   2. captura de la entrada del núcleo y del broker, 600 s, en paralelo, y
#      la espera de sus archivos de lista;
#   3. la espera a que terminen las dos capturas;
#   4. docker compose stop de los dos simuladores;
#   5. porcentaje-persistido.ps1 (espera los pendientes en 0 y el piso de
#      confirmación) y contadores al final.
#
#   .\corrida-10min.ps1 -Carpeta <esta carpeta> -Tablero cerrado
param(
    [Parameter(Mandatory)] [string]$Carpeta,
    [Parameter(Mandatory)] [ValidateSet('abierto', 'cerrado')] [string]$Tablero,
    [int]$DuracionSegundos = 600,
    [string]$Proyecto = 'ensayo-a11',
    [string]$Repositorio = 'C:\Repos\Industrial-telemetry-data-pipeline'
)
$Scripts = Join-Path $Repositorio 'scripts'
. (Join-Path $Scripts 'comun.ps1')
Comprobar-Carpeta $Carpeta
$rutaBitacora = Archivo $Carpeta 'bitacora.txt'
function Anotar([string]$Texto) {
    $linea = "$(Hora) $Texto"
    Add-Content -LiteralPath $rutaBitacora -Value $linea -Encoding UTF8
    $linea
}
function Script([string]$Nombre, [string[]]$Argumentos) {
    $salida = Ejecutar-Nativo { powershell.exe -NoProfile -File (Join-Path $Scripts $Nombre) @Argumentos }
    $codigo = $LASTEXITCODE
    Anotar "$Nombre terminó con código ${codigo}: $(@($salida) -join ' | ')"
    if ($codigo -ne 0) { throw "$Nombre terminó con código $codigo" }
}

Anotar "inicio de la corrida, proyecto $Proyecto, $DuracionSegundos s, tablero declarado $Tablero"
Script 'configuracion-efectiva.ps1' @('-Carpeta', $Carpeta, '-Proyecto', $Proyecto, '-Tablero', $Tablero)
Script 'contadores.ps1' @('-Carpeta', $Carpeta, '-Proyecto', $Proyecto, '-Momento', 'inicio')

# 2. Las dos capturas.
function Lanzar([string]$Nombre, [string[]]$Argumentos, [string]$Base) {
    $p = Start-Process powershell.exe -ArgumentList (@('-NoProfile', '-File', (Join-Path $Scripts $Nombre)) + $Argumentos) `
        -RedirectStandardOutput (Join-Path $Carpeta "salida-$Base.txt") -RedirectStandardError (Join-Path $Carpeta "errores-$Base.txt") -PassThru -WindowStyle Hidden
    [void]$p.Handle
    Anotar "lanzado $Nombre ($Base), PID $($p.Id)"
    $p
}
$capturas = [ordered]@{
    'captura-nucleo-lista.txt' = (Lanzar 'capturar-red.ps1' @('-Carpeta', $Carpeta, '-Proyecto', $Proyecto, '-Servicio', 'nucleo', '-DuracionSegundos', "$DuracionSegundos") 'capturar-red-nucleo')
    'mqtt-broker-lista.txt' = (Lanzar 'capturar-mqtt.ps1' @('-Carpeta', $Carpeta, '-Proyecto', $Proyecto, '-DuracionSegundos', "$DuracionSegundos") 'capturar-mqtt')
}
foreach ($lista in $capturas.Keys) {
    $limite = (Get-Date).AddSeconds(90)
    while (-not (Test-Path -LiteralPath (Join-Path $Carpeta $lista))) {
        if ($capturas[$lista].HasExited) { throw "La captura de $lista terminó antes de quedar lista (código $($capturas[$lista].ExitCode))" }
        if ((Get-Date) -gt $limite) { throw "La captura de $lista no quedó lista en 90 s" }
        Start-Sleep -Milliseconds 200
    }
    Anotar "$lista`: $(Get-Content -LiteralPath (Join-Path $Carpeta $lista) -Encoding UTF8)"
}

# 3. La espera a que terminen.
foreach ($lista in $capturas.Keys) {
    $p = $capturas[$lista]
    if (-not $p.WaitForExit(($DuracionSegundos + 300) * 1000)) {
        Stop-Process -Id $p.Id -Force
        throw "La captura de $lista no terminó en el tiempo pedido más 300 s y se detuvo por su PID ($($p.Id))"
    }
    Anotar "terminó la captura de $lista con código $($p.ExitCode)"
    if ($p.ExitCode -ne 0) { throw "La captura de $lista terminó con código $($p.ExitCode)" }
}

# 4. Los simuladores detenidos: desde acá no entra telemetría nueva.
Push-Location $Repositorio
try {
    $salida = Ejecutar-Nativo { docker compose -p $Proyecto stop simulador-modbus simulador-mqtt }
    $codigo = $LASTEXITCODE
} finally { Pop-Location }
Anotar "docker compose -p $Proyecto stop simulador-modbus simulador-mqtt terminó con código ${codigo}: $(@($salida) -join ' | ')"
if ($codigo -ne 0) { throw 'No se pudieron detener los simuladores' }

# 5. Porcentaje y contadores al final.
Script 'porcentaje-persistido.ps1' @('-Carpeta', $Carpeta, '-Proyecto', $Proyecto)
Script 'contadores.ps1' @('-Carpeta', $Carpeta, '-Proyecto', $Proyecto, '-Momento', 'fin')
Anotar 'fin de la corrida'
