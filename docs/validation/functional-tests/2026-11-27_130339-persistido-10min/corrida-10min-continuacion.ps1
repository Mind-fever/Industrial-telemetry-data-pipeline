# Continuación de corrida-10min.ps1 (paso 4 de A11). La primera ejecución se
# cortó después de que las dos capturas quedaron listas: su función Lanzar
# devolvía también la línea que anotaba en la bitácora, y la espera de los
# procesos falló ("[System.String] no contiene ningún método llamado
# WaitForExit"). Las capturas son procesos aparte y siguieron sus 600 s. Esta
# continuación hace los pasos 3 a 5 sobre esos mismos procesos, identificados
# por el PID que anotó la bitácora, y agrega sus líneas a la misma bitácora.
#
#   .\corrida-10min-continuacion.ps1 -Carpeta <esta carpeta> -PidNucleo 46100 -PidMqtt 51348
param(
    [Parameter(Mandatory)] [string]$Carpeta,
    [Parameter(Mandatory)] [int]$PidNucleo,
    [Parameter(Mandatory)] [int]$PidMqtt,
    [string]$Proyecto = 'ensayo-a11',
    [string]$Repositorio = 'C:\Repos\Industrial-telemetry-data-pipeline'
)
$Scripts = Join-Path $Repositorio 'scripts'
. (Join-Path $Scripts 'comun.ps1')
Comprobar-Carpeta $Carpeta
$rutaBitacora = Join-Path $Carpeta 'bitacora.txt'
function Anotar([string]$Texto) {
    $linea = "$(Hora) $Texto"
    Add-Content -LiteralPath $rutaBitacora -Value $linea -Encoding UTF8
    $linea
}
function Script([string]$Nombre, [string[]]$Argumentos) {
    $salida = Ejecutar-Nativo { powershell.exe -NoProfile -File (Join-Path $Scripts $Nombre) @Argumentos }
    $codigo = $LASTEXITCODE
    [void](Anotar "$Nombre terminó con código ${codigo}: $(@($salida) -join ' | ')")
    if ($codigo -ne 0) { throw "$Nombre terminó con código $codigo" }
}

[void](Anotar "continuación (corrida-10min-continuacion.ps1): la primera ejecución se cortó al esperar las capturas; se retoma con los PID $PidNucleo y $PidMqtt")

# 3. La espera a que terminen las dos capturas. El código de salida de un
# proceso que no lanzó este script no se puede leer: se exige, en cambio, la
# línea "completa: si" que cada captura escribe al terminar bien.
foreach ($par in @(@($PidNucleo, 'captura-nucleo.txt'), @($PidMqtt, 'mqtt-broker-info.txt'))) {
    $p = Get-Process -Id $par[0] -ErrorAction SilentlyContinue
    if ($p) {
        if (-not $p.WaitForExit(1200000)) { throw "El proceso $($par[0]) no terminó en 20 minutos" }
    }
    [void](Anotar "terminó el proceso $($par[0])")
    $info = Join-Path $Carpeta $par[1]
    if (-not (Test-Path -LiteralPath $info)) { throw "Falta $($par[1]): la captura no terminó bien" }
    $completa = Get-Content -LiteralPath $info -Encoding UTF8 | Where-Object { $_.StartsWith('completa: ') }
    [void](Anotar "$($par[1]): $completa")
    if ($completa -cne 'completa: si') { throw "La captura de $($par[1]) no está completa" }
}

# 4. Los simuladores detenidos: desde acá no entra telemetría nueva.
Push-Location $Repositorio
try {
    $salida = Ejecutar-Nativo { docker compose -p $Proyecto stop simulador-modbus simulador-mqtt }
    $codigo = $LASTEXITCODE
} finally { Pop-Location }
[void](Anotar "docker compose -p $Proyecto stop simulador-modbus simulador-mqtt terminó con código ${codigo}: $(@($salida) -join ' | ')")
if ($codigo -ne 0) { throw 'No se pudieron detener los simuladores' }

# 5. Porcentaje y contadores al final.
Script 'porcentaje-persistido.ps1' @('-Carpeta', $Carpeta, '-Proyecto', $Proyecto)
Script 'contadores.ps1' @('-Carpeta', $Carpeta, '-Proyecto', $Proyecto, '-Momento', 'fin')
[void](Anotar 'fin de la corrida')
