# Muestrea CPU y memoria de los contenedores del proyecto con docker stats y
# registra los eventos oom de Docker durante toda la corrida (A4, 4.7; A13).
#
# Archivos: recursos.csv (una fila por contenedor y muestra, con la hora de la
# estación al pedir la toma y al recibirla, hora_fin, agregada en A13, el
# estado del contenedor y el dato crudo de Docker),
# muestras-ausentes.csv (las tomas en que docker stats falló, con hora y
# causa), estado-inicio.csv y estado-fin.csv (reinicios y terminación por
# memoria de cada contenedor), eventos-oom.jsonl (los eventos tal como los da
# Docker), eventos-oom.csv (uno por evento, con el ID y el proyecto del
# contenedor afectado, aunque no sea del proyecto) y cobertura-oom.txt (si el
# observador de eventos cubrió toda la corrida).
#
# CPU: docker stats da el porcentaje relativo a un núcleo (100 % es un núcleo
# entero y puede pasar de 100 con varios). El límite de cada contenedor va al
# lado en la misma unidad: 25 % para 0,25 núcleos.
#
# Estado: un contenedor detenido aparece con 0 B y 0 procesos. La columna
# estado permite calcular el consumo de un servicio mientras corría (solo las
# filas en ejecución) y el del entorno durante todo el escenario (todas las
# filas), cada uno con su denominador.
#
#   .\scripts\muestrear-recursos.ps1 -Carpeta $c -Proyecto ensayo-a10-p4 -DuracionSegundos 600
param(
    [Parameter(Mandatory)] [string]$Carpeta,
    [Parameter(Mandatory)] [string]$Proyecto,
    [Parameter(Mandatory)] [int]$DuracionSegundos,
    [int]$IntervaloSegundos = 5
)
. $PSScriptRoot\comun.ps1
Comprobar-Carpeta $Carpeta
$rutaRec = Archivo $Carpeta 'recursos.csv'
$rutaAus = Archivo $Carpeta 'muestras-ausentes.csv'
$rutaIni = Archivo $Carpeta 'estado-inicio.csv'
$rutaFin = Archivo $Carpeta 'estado-fin.csv'
$rutaOom = Archivo $Carpeta 'eventos-oom.jsonl'
$rutaOomCsv = Archivo $Carpeta 'eventos-oom.csv'
$rutaOomErr = Archivo $Carpeta 'eventos-oom.err'
$rutaCob = Archivo $Carpeta 'cobertura-oom.txt'

function Estado([string]$ruta) {
    Contenedores $Proyecto | ForEach-Object {
        [pscustomobject]@{
            hora = Hora; servicio = $_.Config.Labels.'com.docker.compose.service'; contenedor = $_.Name.TrimStart('/')
            id = $_.Id; estado = $_.State.Status; reinicios = $_.RestartCount; terminado_por_memoria = $_.State.OOMKilled
            inicio = $_.State.StartedAt
        }
    } | Export-Csv -LiteralPath $ruta -NoTypeInformation -Encoding UTF8
}

# Convierte "12.5MiB" o "1.2GiB" de docker stats a bytes.
function Bytes([string]$texto) {
    if ($texto -notmatch '^([\d.]+)\s*([KMGT]?i?B)$') { return $null }
    $f = @{ 'B' = 1; 'KiB' = 1KB; 'MiB' = 1MB; 'GiB' = 1GB; 'TiB' = 1TB; 'kB' = 1e3; 'MB' = 1e6; 'GB' = 1e9 }
    [long]([double]::Parse($Matches[1], [Globalization.CultureInfo]::InvariantCulture) * $f[$Matches[2]])
}

# Límites y estado actual de los contenedores del proyecto, por nombre.
function Inspeccionar {
    $d = @{}
    foreach ($k in Contenedores $Proyecto) {
        $d[$k.Name.TrimStart('/')] = [pscustomobject]@{
            servicio = $k.Config.Labels.'com.docker.compose.service'
            cpu = $k.HostConfig.NanoCpus / 1e7          # en % de un núcleo; 0 es sin límite
            memoria = $k.HostConfig.Memory              # en bytes; 0 es sin límite
            estado = $k.State.Status
        }
    }
    $d
}

Estado $rutaIni
# Los eventos se leen mientras ocurren, con un proceso propio: el registro de
# eventos de Docker es corto y se llena con los chequeos de salud, así que
# pedirlos al final con --since podría no encontrarlos.
$eventos = Start-Process -FilePath docker -ArgumentList 'events', '--filter', 'event=oom', '--format', '"{{json .}}"' `
    -RedirectStandardOutput $rutaOom -RedirectStandardError $rutaOomErr -NoNewWindow -PassThru
$inicio = Hora
$finObservador = $null

try {
    $fin = (Get-Date).AddSeconds($DuracionSegundos)
    while ((Get-Date) -lt $fin) {
        if (-not $finObservador -and $eventos.HasExited) { $finObservador = Hora }
        $hora = Hora
        $contenedores = Inspeccionar
        $nombres = @($contenedores.Keys)
        $salida = Ejecutar-Nativo { docker stats --no-stream --format '{{json .}}' $nombres }
        $codigoStats = $LASTEXITCODE
        # docker stats tarda varios segundos: la toma ocurre entre hora y
        # hora_fin. A13 lo usa para saber si una toma cruza un borde de la
        # ventana de medición.
        $horaFin = Hora
        if ($codigoStats -ne 0) {
            [pscustomobject]@{ hora = $hora; causa = "docker stats falló (código $codigoStats): $(($salida | Select-Object -First 2) -join ' ')" } |
                Export-Csv -LiteralPath $rutaAus -Append -NoTypeInformation -Encoding UTF8
        }
        else {
            foreach ($linea in $salida) {
                $m = $linea | ConvertFrom-Json
                $l = $contenedores[$m.Name]
                $uso = $m.MemUsage.Split('/')[0].Trim()
                [pscustomobject]@{
                    hora = $hora; servicio = $l.servicio; contenedor = $m.Name; estado = $l.estado
                    cpu_pct_100_es_un_nucleo = $m.CPUPerc.TrimEnd('%')
                    limite_cpu_pct_100_es_un_nucleo = $(if ($l.cpu -gt 0) { [string]$l.cpu } else { 'sin límite' })
                    memoria_bytes = Bytes $uso; limite_memoria_bytes = $(if ($l.memoria -gt 0) { $l.memoria } else { 'sin límite' })
                    pids = $m.PIDs; cpu_texto = $m.CPUPerc; memoria_texto = $m.MemUsage; hora_fin = $horaFin
                } | Export-Csv -LiteralPath $rutaRec -Append -NoTypeInformation -Encoding UTF8
            }
        }
        Start-Sleep -Seconds $IntervaloSegundos
    }
}
finally {
    Start-Sleep -Seconds 1
    if (-not $finObservador -and $eventos.HasExited) { $finObservador = Hora }
    Stop-Process -Id $eventos.Id -ErrorAction SilentlyContinue
    Estado $rutaFin
}

$oom = @(Get-Content -LiteralPath $rutaOom -ErrorAction SilentlyContinue | Where-Object { $_.Trim() } | ForEach-Object {
        $e = $_ | ConvertFrom-Json
        [pscustomobject]@{
            hora = [DateTimeOffset]::FromUnixTimeMilliseconds([long]($e.timeNano / 1000000)).ToLocalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffzzz')
            id = $e.Actor.ID; contenedor = $e.Actor.Attributes.name; proyecto = $e.Actor.Attributes.'com.docker.compose.project'
            del_proyecto = $(if ($e.Actor.Attributes.'com.docker.compose.project' -eq $Proyecto) { 'si' } else { 'no' })
        }
    })
if ($oom.Count -gt 0) { $oom | Export-Csv -LiteralPath $rutaOomCsv -NoTypeInformation -Encoding UTF8 }
else { '"hora","id","contenedor","proyecto","del_proyecto"' | Set-Content -LiteralPath $rutaOomCsv -Encoding UTF8 }

# Sin observador durante toda la corrida, un cero de eventos no dice nada.
if ($finObservador) {
    $cobertura = "cobertura OOM incompleta: el observador de eventos (docker events) terminó antes que la corrida; se lo notó a las $finObservador (corrida desde $inicio). Eventos registrados mientras corrió: $($oom.Count)."
}
else {
    $cobertura = "cobertura OOM completa: el observador de eventos corrió desde $inicio hasta el final. Eventos oom: $($oom.Count) (del proyecto: $(@($oom | Where-Object del_proyecto -eq 'si').Count))."
}
$cobertura | Set-Content -LiteralPath $rutaCob -Encoding UTF8
$ausentes = 0
if (Test-Path -LiteralPath $rutaAus) { $ausentes = @(Import-Csv -LiteralPath $rutaAus).Count }
"Recursos guardados en $Carpeta. Muestras ausentes: $ausentes. $cobertura"
