# Restablece InfluxDB después de un corte y registra los hitos de la
# recuperación con la hora de la estación, cada uno con su propia evidencia
# (A4, 4.6 y 4.8; para A12). La observación empieza antes del restablecimiento,
# porque la persistencia puede escribir antes de que /ping responda.
#
#   La base volvió a responder: primer 204 de /ping.
#   Telemetría volvió a escribirse: primer 204 de telemetría después del fallo,
#     desde el log de la persistencia (lote.go, confirmar).
#   Primer avance del piso de confirmación del consumidor de telemetría: es
#     una observación de JetStream, posterior al 204, y un mensaje viejo
#     pendiente puede frenarlo.
#   El consumidor alcanzó la secuencia objetivo: la última secuencia del stream
#     leída antes de ordenar el restablecimiento; delimita el atraso hasta esa
#     lectura. El cruce cae entre dos lecturas del sondeo.
#
# Si falta una observación (no existe el stream o el consumidor, falta un
# campo, falló docker logs), el hito queda "sin observación": nunca se
# anuncia un hito que no se observó. Un docker compose start fallido invalida
# el intento de recuperación. Que se persistió todo el conjunto no lo afirma
# este script: lo comprueba A12 por identidades, valor, unidad y timestamp.
#
# Archivos: hitos.csv (los hitos en el orden observado), sondeo.csv (cada
# lectura del piso de confirmación), persistencia.log (log de la persistencia
# desde antes del restablecimiento) y hitos.txt (el resumen).
#
#   .\scripts\hitos-corte.ps1 -Carpeta $c -Proyecto ensayo-a10-p4
param(
    [Parameter(Mandatory)] [string]$Carpeta,
    [Parameter(Mandatory)] [string]$Proyecto,
    [int]$PlazoSegundos = 300,
    [int]$SondeoMilisegundos = 500
)
. $PSScriptRoot\comun.ps1
Comprobar-Carpeta $Carpeta
$rutaHitos = Archivo $Carpeta 'hitos.csv'
$rutaSondeo = Archivo $Carpeta 'sondeo.csv'
$rutaLog = Archivo $Carpeta 'persistencia.log'
$rutaTxt = Archivo $Carpeta 'hitos.txt'

if ((Contenedor $Proyecto 'influxdb').State.Running) { throw 'InfluxDB ya está corriendo: este script empieza con la base detenida' }
Comprobar-Puertos $Proyecto
$formato = 'yyyy-MM-ddTHH:mm:ss.fffzzz'

# Una lectura del piso de confirmación y de la última secuencia. Si falta el
# stream, el consumidor o uno de los dos campos, la lectura queda sin
# observación (un 0 explícito es válido).
function Piso {
    $l = [pscustomobject]@{ hora = [DateTimeOffset]::Now; observado = $false; piso = $null; ultima = $null; motivo = '' }
    try { $s = Leer-Jsz | Where-Object name -eq 'TELEMETRIA' }
    catch { $l.motivo = "/jsz no respondió: $($_.Exception.Message)"; return $l }
    if (-not $s) { $l.motivo = 'no existe el stream TELEMETRIA'; return $l }
    $c = $s.consumer_detail | Where-Object name -eq 'persistencia'
    if (-not $c) { $l.motivo = 'no existe el consumidor persistencia'; return $l }
    if ($null -eq $c.ack_floor -or $null -eq $c.ack_floor.stream_seq) { $l.motivo = 'falta ack_floor.stream_seq'; return $l }
    if ($null -eq $s.state -or $null -eq $s.state.last_seq) { $l.motivo = 'falta state.last_seq'; return $l }
    $l.observado = $true; $l.piso = [long]$c.ack_floor.stream_seq; $l.ultima = [long]$s.state.last_seq
    $l
}

$hitos = New-Object System.Collections.Generic.List[object]
function Hito($instante, [string]$que, [string]$evidencia, [string]$detalle) {
    $hitos.Add([pscustomobject]@{ instante = $instante; hito = $que; evidencia = $evidencia; detalle = $detalle })
}
function Escribir([string[]]$extra) {
    $ordenados = $hitos | Sort-Object { $_.instante }
    $ordenados | Select-Object @{ n = 'instante'; e = { $_.instante.ToString($formato) } }, hito, evidencia, detalle |
        Export-Csv -LiteralPath $rutaHitos -NoTypeInformation -Encoding UTF8
    $txt = @($ordenados | ForEach-Object { "$($_.instante.ToString($formato))  $($_.hito) ($($_.evidencia)) $($_.detalle)" }) + $extra
    $txt += 'Que se persistió todo el conjunto no lo afirma este script: lo comprueba A12 por identidades.'
    $txt | Set-Content -LiteralPath $rutaTxt -Encoding UTF8
    $txt
}

# El log se delimita desde antes del restablecimiento.
$desdeLog = [DateTimeOffset]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
$antes = Piso
if ($antes.observado) {
    $objetivo = $antes.ultima
    Hito $antes.hora 'Se leyó la secuencia objetivo' '/jsz, última secuencia de TELEMETRIA' "objetivo $objetivo; piso de confirmación $($antes.piso)"
}
else {
    $objetivo = $null
    Hito $antes.hora 'Secuencia objetivo sin observación' '/jsz' $antes.motivo
}

$salidaStart = Ejecutar-Nativo { docker compose -p $Proyecto start influxdb }
$codigoStart = $LASTEXITCODE
$start = [DateTimeOffset]::Now
if ($codigoStart -ne 0) {
    Hito $start 'docker compose start falló' 'código de salida' "código $codigoStart"
    Escribir @("El restablecimiento falló (código $codigoStart): este intento de recuperación no sirve.", ($salidaStart -join ' '))
    exit 1
}
Hito $start 'Volvió docker compose start' 'reloj de la estación' ''

$ping = $null; $avance = $null; $alcance = $null; $anterior = $antes; $lecturas = 0; $alcanceEnLectura = 0; $sinObservacion = 0
$plazo = $start.AddSeconds($PlazoSegundos)
$proximoSondeo = [DateTimeOffset]::Now
while ([DateTimeOffset]::Now -lt $plazo -and -not ($ping -and ($alcance -or $null -eq $objetivo))) {
    if (-not $ping) {
        try {
            $r = Invoke-WebRequest "$InfluxUrl/ping" -UseBasicParsing -TimeoutSec 1
            if ($r.StatusCode -eq 204) { $ping = [DateTimeOffset]::Now }
        }
        catch { }
    }
    if ([DateTimeOffset]::Now -ge $proximoSondeo) {
        $l = Piso
        [pscustomobject]@{ hora = $l.hora.ToString($formato); piso_confirmacion = $l.piso; ultima_secuencia = $l.ultima
            observacion = $(if ($l.observado) { 'observado' } else { "sin observación: $($l.motivo)" }) } |
            Export-Csv -LiteralPath $rutaSondeo -Append -NoTypeInformation -Encoding UTF8
        $lecturas++
        if ($l.observado) {
            if (-not $avance -and $antes.observado -and $l.piso -gt $antes.piso) { $avance = @($anterior, $l) }
            if (-not $alcance -and $null -ne $objetivo -and $l.piso -ge $objetivo) { $alcance = @($anterior, $l); $alcanceEnLectura = $lecturas }
            $anterior = $l
        }
        else { $sinObservacion++ }
        $proximoSondeo = [DateTimeOffset]::Now.AddMilliseconds($SondeoMilisegundos)
    }
    if (-not $ping) { Start-Sleep -Milliseconds 100 } else { Start-Sleep -Milliseconds 50 }
}

# Primer 204 de telemetría desde el log, con el instante que le pone Docker
# (UTC, nanosegundos) pasado a la hora local de la estación.
try {
    $idPersistencia = (Contenedor $Proyecto 'persistencia').Id
    $log = Ejecutar-Nativo { docker logs --timestamps --since $desdeLog $idPersistencia }
    $codigoLog = $LASTEXITCODE
}
catch { $log = @("sin observación: $($_.Exception.Message)"); $codigoLog = -1; $motivoLog = $_.Exception.Message }
$log | Set-Content -LiteralPath $rutaLog -Encoding UTF8
$tel204 = $null
if ($codigoLog -eq 0) {
    $linea = $log | Where-Object { $_ -match '^(\S+) .*\btelemetria: InfluxDB respond.{1,3} 204 \(primera escritura' } | Select-Object -First 1
    if ($linea) {
        $t = ($linea -split ' ')[0] -replace '(\.\d{7})\d*Z$', '$1Z'
        $tel204 = [DateTimeOffset]::Parse($t, [Globalization.CultureInfo]::InvariantCulture).ToLocalTime()
    }
}

if ($ping) { Hito $ping 'La base volvió a responder' 'primer 204 de /ping' "$([math]::Round(($ping - $start).TotalMilliseconds)) ms después del retorno de start" }
if ($tel204) { Hito $tel204 'Telemetría volvió a escribirse' 'log de la persistencia (instante de Docker)' 'primer 204 de telemetría desde el último fallo' }
if ($avance) { Hito $avance[1].hora 'Primer avance del piso de confirmación' '/jsz, consumidor persistencia' "de $($antes.piso) a $($avance[1].piso); la lectura anterior fue a las $($avance[0].hora.ToString($formato))" }
if ($alcance) {
    if ($alcanceEnLectura -eq 1) {
        $nota = "ya se había alcanzado en esta lectura, la primera después del restablecimiento (piso $($alcance[1].piso), objetivo $objetivo)"
    }
    else { $nota = "piso $($alcance[1].piso) >= objetivo $objetivo; el cruce cae entre $($alcance[0].hora.ToString($formato)) y esta lectura" }
    Hito $alcance[1].hora 'El consumidor alcanzó la secuencia objetivo' '/jsz, piso de confirmación' $nota
}

$extra = @()
if (-not $ping) { $extra += "La base no respondió /ping dentro de $PlazoSegundos s." }
if ($codigoLog -eq -1) { $extra += "Telemetría volvió a escribirse: sin observación ($motivoLog)." }
elseif ($codigoLog -ne 0) { $extra += "Telemetría volvió a escribirse: sin observación (docker logs falló, código $codigoLog)." }
elseif (-not $tel204) { $extra += 'Telemetría volvió a escribirse: no se encontró en el log el primer 204 de telemetría después del fallo.' }
if (-not $antes.observado) { $extra += "Primer avance del piso y alcance de la secuencia objetivo: sin observación ($($antes.motivo) antes del restablecimiento)." }
elseif (-not $alcance) {
    if ($lecturas -eq $sinObservacion) { $extra += 'Alcance de la secuencia objetivo: sin observación (ninguna lectura del sondeo tuvo los datos).' }
    else { $extra += "El piso de confirmación no alcanzó la secuencia objetivo dentro de $PlazoSegundos s." }
}
if ($sinObservacion -gt 0) { $extra += "Lecturas del sondeo sin observación: $sinObservacion de $lecturas (ver sondeo.csv)." }
Escribir $extra
