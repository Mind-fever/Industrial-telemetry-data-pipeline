# Serie de A13: corridas de régimen nominal (corrida-regimen.ps1). La lanza
# una tarea programada de Windows con la ventana visible (con la ventana
# oculta, el banco de A12 daba unos 23 s).
#
# Corrida e intento (revisión de Codex del paso 1 de A13): cada corrida tiene
# un número lógico (1, 2, 3) y puede necesitar varios intentos. Cada intento
# usa un proyecto Compose propio, <prefijo>-<corrida>-i<intento>, con
# volúmenes nuevos: si el banco o la energía rechazan después de levantar el
# proyecto, ese intento termina antes de medir, su proyecto se detiene (con
# los volúmenes, que quedan como evidencia) y el siguiente intento de la misma
# corrida levanta otro proyecto. El número de intento es el primero cuyo
# proyecto no tiene contenedores ni volúmenes, así que un relanzamiento
# tampoco reutiliza los de un intento anterior.
#
# Antes de medir, en cada intento, y si algo falla no se mide:
#   - no corre ningún contenedor de otro proyecto (se informa su nombre; la
#     detención queda a cargo de Santiago) y la serie termina;
#   - se levanta el proyecto (COMPOSE_PARALLEL_LIMIT=1: en A11 BuildKit cortó
#     compilando en paralelo);
#   - el banco da 16 s o menos, con la regla de banco.ps1 (Evaluar-Banco):
#     los dos tiempos del mismo intento, sin diferencias entre las salidas,
#     y como única excepción aceptada la falta de memoria conocida en la
#     comparación final, que se anota en la bitácora;
#   - la notebook está enchufada y en máximo rendimiento (modo "Mejor
#     rendimiento" sobre el plan, o plan de alto o máximo rendimiento).
# Un rechazo del banco o de la energía pasa al intento siguiente, hasta
# -MaxIntentos, después de -EsperaReintentoSegundos. Cualquier otra falla
# (un comando de Docker que no termina bien, el banco que no corre) termina
# la serie: una consulta fallida no acredita una lista vacía.
#
# -RechazarBancoEnIntento simula un rechazo del banco en esos intentos, para
# probar el reintento de forma determinista: el banco corre igual y su valor
# real queda en la bitácora junto a la simulación.
#
# El banco y la energía van solo a la bitácora (-Bitacora, fuera del
# repositorio). En la carpeta de cada intento que mide quedan este script
# (regimen.ps1) e intento.txt (corrida, intento, proyecto y argumentos).
# Después de medir se detiene el proyecto. La serie termina ante un código
# distinto de 0 o un OOM.
param(
    [Parameter(Mandatory)] [string]$Bitacora,
    [int[]]$Corridas = @(1, 2, 3),
    [string]$Prefijo = 'ensayo-a13',
    [string]$Escenario = 'regimen-60min',
    [int]$SegundosEstabilizacion = 300,
    [int]$SegundosMedicion = 3600,
    [int]$MaxIntentos = 3,
    [int]$EsperaReintentoSegundos = 120,
    [int[]]$RechazarBancoEnIntento = @()
)
$ErrorActionPreference = 'Continue'
$Host.UI.RawUI.WindowTitle = "A13 $Escenario - NO CERRAR"
Set-Location 'C:\Repos\Industrial-telemetry-data-pipeline'
. $PSScriptRoot\banco.ps1
function Anotar([string]$t) { "$((Get-Date).ToString('yyyy-MM-dd HH:mm:ss')) $t" | Add-Content -LiteralPath $Bitacora -Encoding UTF8 }
function Terminar([string]$Motivo) { Anotar "la serie termina: $Motivo"; exit 1 }

# Corre un comando nativo y devuelve su código y su salida como texto.
function Nativo([scriptblock]$Comando) {
    $salida = @(& $Comando 2>&1 | ForEach-Object { "$_" })
    [pscustomobject]@{ codigo = $LASTEXITCODE; salida = $salida }
}

function Detener([string]$Proyecto) {
    $r = Nativo { docker compose -p $Proyecto stop }
    Anotar "proyecto $Proyecto detenido con stop: código $($r.codigo)"
    if ($r.codigo -ne 0) { Terminar "docker compose stop de $Proyecto falló: $($r.salida | Select-Object -Last 3)" }
}

# Contenedores en marcha que no son del proyecto indicado (con '', todos los
# que estén en marcha, tengan o no etiqueta de proyecto).
function Otros-En-Marcha([string]$Proyecto) {
    # Sin comillas dentro de --format: PowerShell 5.1 las pasa mal a un
    # programa nativo ({{.Label "..."}} terminaba en un error de plantilla).
    # Se leen todas las etiquetas y se busca la del proyecto.
    $r = Nativo { docker ps --format '{{.Names}}|{{.Labels}}' }
    if ($r.codigo -ne 0) { Terminar "docker ps falló (código $($r.codigo)): $($r.salida | Select-Object -First 2)" }
    @($r.salida | Where-Object { $_ } | ForEach-Object {
            $i = $_.IndexOf('|')
            $m = [regex]::Match($_.Substring($i + 1), '(?:\A|,)com\.docker\.compose\.project=([^,]*)')
            $proy = $(if ($m.Success) { $m.Groups[1].Value } else { '' })
            if (-not $Proyecto -or $proy -cne $Proyecto) { $_.Substring(0, $i) }
        })
}

function Proyecto-Libre([string]$Proyecto) {
    $c = Nativo { docker ps -a --filter "label=com.docker.compose.project=$Proyecto" --format '{{.Names}}' }
    if ($c.codigo -ne 0) { Terminar "docker ps -a falló (código $($c.codigo))" }
    $v = Nativo { docker volume ls --filter "label=com.docker.compose.project=$Proyecto" --format '{{.Name}}' }
    if ($v.codigo -ne 0) { Terminar "docker volume ls falló (código $($v.codigo))" }
    (@($c.salida | Where-Object { $_ }).Count -eq 0) -and (@($v.salida | Where-Object { $_ }).Count -eq 0)
}

$MejorRendimiento = 'ded574b5-45a0-4f42-8737-46345c09c238'
$PlanesMaximos = @('8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c', 'e9a42b02-d5df-448d-aa00-03f14749eb61')
function Energia-Ok {
    Add-Type -AssemblyName System.Windows.Forms
    $linea = [System.Windows.Forms.SystemInformation]::PowerStatus.PowerLineStatus
    $p = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Power\User\PowerSchemes'
    $max = ($p.ActiveOverlayAcPowerScheme -eq $MejorRendimiento) -or ($PlanesMaximos -contains $p.ActivePowerScheme)
    Anotar "energía: alimentación $linea, plan $($p.ActivePowerScheme), modo en corriente $($p.ActiveOverlayAcPowerScheme)"
    ("$linea" -eq 'Online') -and $max
}

Anotar "inicio de la serie: escenario $Escenario, prefijo $Prefijo, corridas $($Corridas -join ', '), estabilización $SegundosEstabilizacion s, medición $SegundosMedicion s, hasta $MaxIntentos intentos$(if ($RechazarBancoEnIntento.Count -gt 0) { ", rechazo simulado del banco en el intento $($RechazarBancoEnIntento -join ', ')" })"
foreach ($n in $Corridas) {
    $intento = 1
    $usados = 0
    $midio = $false
    while (-not $midio) {
        while (-not (Proyecto-Libre "$Prefijo-$n-i$intento")) { $intento++ }
        $usados++
        if ($usados -gt $MaxIntentos) { Terminar "corrida $n sin intento aceptado después de $MaxIntentos intentos" }
        $proyecto = "$Prefijo-$n-i$intento"
        Anotar "== corrida $n, intento $intento, proyecto $proyecto"
        $otros = Otros-En-Marcha ''
        if ($otros.Count -gt 0) { Terminar "corrida $n, intento $intento, proyecto ${proyecto}: hay contenedores de otro proyecto en marcha: $($otros -join ', ')" }

        $env:COMPOSE_PARALLEL_LIMIT = '1'
        $r = Nativo { docker compose -p $proyecto up -d --build --wait }
        Anotar "up de ${proyecto}: código $($r.codigo)"
        if ($r.codigo -ne 0) { Anotar "salida: $($r.salida | Select-Object -Last 5)"; Detener $proyecto; Terminar "corrida $n, intento ${intento}: docker compose up falló" }
        $otros = Otros-En-Marcha $proyecto
        if ($otros.Count -gt 0) { Detener $proyecto; Terminar "corrida $n, intento ${intento}: hay contenedores de otro proyecto en marcha: $($otros -join ', ')" }

        $banco = Nativo { powershell.exe -NoProfile -File 'docs\validation\resilience-tests\2026-11-30_061734-medicion-etapas\banco-comparar.ps1' }
        $eb = Evaluar-Banco $banco.codigo $banco.salida
        Anotar "banco: repositorio $($eb.repositorio) s, variante $($eb.variante) s, código de salida $($eb.codigo)$(if ($eb.comparacion) { ", $($eb.comparacion)" })"
        if ($eb.resultado -ceq 'frenar') { Detener $proyecto; Terminar "corrida $n, intento ${intento}: $($eb.motivo): $($banco.salida -join ' | ')" }
        $motivo = ''
        if ($eb.resultado -ceq 'rechazo') { $motivo = "rechazo por rendimiento: $($eb.motivo)" }
        elseif ($RechazarBancoEnIntento -contains $intento) { $motivo = "rechazo simulado del banco (prueba del lanzador; banco real aceptado, variante de $($eb.variante) s)" }
        elseif (-not (Energia-Ok)) { $motivo = 'la notebook no está enchufada o no está en máximo rendimiento' }
        if ($motivo) {
            Anotar "corrida $n, intento $intento, proyecto ${proyecto}: se detiene antes de medir: $motivo"
            Detener $proyecto
            Anotar "espera de $EsperaReintentoSegundos s antes del intento siguiente"
            Start-Sleep -Seconds $EsperaReintentoSegundos
            $intento++
            continue
        }

        $c = (.\scripts\nueva-corrida.ps1 -Base docs\validation\metrics-analysis -Escenario "$Escenario-corrida-$n-intento-$intento")
        Copy-Item -LiteralPath $PSCommandPath -Destination (Join-Path $c 'regimen.ps1')
        @(
            "escenario: $Escenario"
            "corrida: $n"
            "intento: $intento"
            "proyecto: $proyecto"
            "estabilización: $SegundosEstabilizacion s"
            "medición: $SegundosMedicion s"
            "intentos anteriores de esta corrida: detenidos antes de medir, con sus proyectos y volúmenes conservados (motivos en la bitácora del lanzador, fuera del repositorio)"
        ) | Set-Content -LiteralPath (Join-Path $c 'intento.txt') -Encoding UTF8
        Anotar "corrida $n, intento ${intento}: lanzada en $c"
        & .\scripts\corrida-regimen.ps1 -Carpeta $c -Proyecto $proyecto -SegundosEstabilizacion $SegundosEstabilizacion -SegundosMedicion $SegundosMedicion *> (Join-Path $c 'salida-orquestador.txt')
        $x = $LASTEXITCODE
        Set-Content -LiteralPath (Join-Path $c 'codigo-orquestador.txt') -Value "codigo de salida de corrida-regimen.ps1: $x" -Encoding UTF8
        Anotar "corrida $n, intento ${intento}: terminó con código $x"
        Detener $proyecto
        $midio = $true
        $oom = (Get-Content -LiteralPath (Join-Path $c 'cobertura-oom.txt') -Encoding UTF8 -ErrorAction SilentlyContinue) -join ' '
        if ($x -ne 0) { Terminar "corrida $n, intento ${intento}: código $x" }
        if ($oom -notmatch 'Eventos oom: 0 ') { Terminar "corrida $n, intento ${intento}: OOM o cobertura incompleta ($oom)" }
    }
}
Anotar 'fin de la serie'
