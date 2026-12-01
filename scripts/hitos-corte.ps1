# Restablece InfluxDB después de un corte y registra los hitos de la
# recuperación con la hora de la estación, cada uno con su propia evidencia
# (A4, 4.6 y 4.8; para A12). La observación empieza antes del restablecimiento,
# porque la persistencia puede escribir antes de que /ping responda: el 204 de
# telemetría puede verse antes que el de /ping, y por eso ningún tiempo se
# mide entre esos dos hitos.
#
# -Modo es el mismo con que cortó cortar-base.ps1: detener se restablece con
# docker compose start y pausar con docker compose unpause. Cada hito lleva
# los milisegundos desde la orden de restablecimiento (desde_orden_ms): todos
# los tiempos de A12 se miden desde esa orden.
#
#   Orden de restablecimiento y retorno del comando: reloj de la estación.
#   Arrancó el contenedor de InfluxDB (solo detener): State.StartedAt de
#     docker inspect, reloj de Docker. Con unpause el proceso sigue con el
#     mismo arranque, y el script lo comprueba.
#   La base volvió a responder: primer 204 de /ping.
#   Telemetría volvió a escribirse: primer 204 de telemetría después del fallo,
#     desde el log de la persistencia (lote.go, confirmar).
#   Primer avance del piso de confirmación del consumidor de telemetría: es
#     una observación de JetStream, posterior al 204, y un mensaje viejo
#     pendiente puede frenarlo.
#   El consumidor alcanzó la secuencia objetivo: la última secuencia del stream
#     leída antes de ordenar el restablecimiento; delimita el atraso hasta esa
#     lectura. Cada lectura del sondeo se fecha con el inicio y el fin de su
#     petición a /jsz: el cruce cae entre el inicio de la última lectura por
#     debajo del objetivo y el fin de la primera que lo alcanza. Si el piso ya
#     estaba en el objetivo antes de la orden, no hay cruce que atribuir a la
#     recuperación y el hito no se emite.
#
# Si falta una observación (no existe el stream o el consumidor, falta un
# campo, falló docker logs), el hito queda "sin observación": nunca se
# anuncia un hito que no se observó. Un docker compose start fallido invalida
# el intento de recuperación. Que se persistió todo el conjunto no lo afirma
# este script: lo comprueba A12 por identidades, valor, unidad y timestamp.
#
# Archivos: hitos.csv (los hitos en el orden observado), sondeo.csv (cada
# lectura del piso de confirmación, con el inicio y el fin de la petición), persistencia.log (log de la persistencia
# desde antes del restablecimiento) y hitos.txt (el resumen).
#
#   .\scripts\hitos-corte.ps1 -Carpeta $c -Proyecto ensayo-a12 -Modo detener
param(
    [Parameter(Mandatory)] [string]$Carpeta,
    [Parameter(Mandatory)] [string]$Proyecto,
    [ValidateSet('detener', 'pausar')] [string]$Modo = 'detener',
    [int]$PlazoSegundos = 300,
    [int]$PlazoComposeSegundos = 120,
    [int]$SondeoMilisegundos = 500
)
. $PSScriptRoot\comun.ps1
Comprobar-Carpeta $Carpeta
$rutaHitos = Archivo $Carpeta 'hitos.csv'
$rutaSondeo = Archivo $Carpeta 'sondeo.csv'
$rutaLog = Archivo $Carpeta 'persistencia.log'
$rutaTxt = Archivo $Carpeta 'hitos.txt'

$influxAntes = Contenedor $Proyecto 'influxdb'
if ($Modo -eq 'detener' -and $influxAntes.State.Running) { throw 'InfluxDB ya está corriendo: con -Modo detener, este script empieza con la base detenida' }
if ($Modo -eq 'pausar' -and -not $influxAntes.State.Paused) { throw "InfluxDB no está en pausa (Status=$($influxAntes.State.Status)): con -Modo pausar, este script empieza con la base pausada" }
Comprobar-Puertos $Proyecto
$formato = 'yyyy-MM-ddTHH:mm:ss.fffzzz'
$verbo = @{ 'detener' = 'start'; 'pausar' = 'unpause' }[$Modo]
$orden = $null

# Una lectura del piso de confirmación y de la última secuencia. Si falta el
# stream, el consumidor o uno de los dos campos, la lectura queda sin
# observación (un 0 explícito es válido).
function Piso {
    $l = [pscustomobject]@{ hora = [DateTimeOffset]::Now; fin = $null; observado = $false; piso = $null; ultima = $null; motivo = '' }
    try { $s = Leer-Jsz | Where-Object name -eq 'TELEMETRIA' }
    catch { $l.fin = [DateTimeOffset]::Now; $l.motivo = "/jsz no respondió: $($_.Exception.Message)"; return $l }
    # hora es el inicio de la petición y fin, el momento en que llegó la
    # respuesta: el valor leído corresponde a algún instante entre los dos.
    $l.fin = [DateTimeOffset]::Now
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
function Desde-Orden($instante) {
    if ($null -eq $orden) { return '' }
    [string][math]::Round(($instante - $orden).TotalMilliseconds)
}
function Escribir([string[]]$extra) {
    $ordenados = $hitos | Sort-Object { $_.instante }
    $ordenados | Select-Object @{ n = 'instante'; e = { $_.instante.ToString($formato) } }, @{ n = 'desde_orden_ms'; e = { Desde-Orden $_.instante } }, hito, evidencia, detalle |
        Export-Csv -LiteralPath $rutaHitos -NoTypeInformation -Encoding UTF8
    $txt = @("modo: $Modo (docker compose $verbo influxdb)") +
        @($ordenados | ForEach-Object { "$($_.instante.ToString($formato))  [$(Desde-Orden $_.instante) ms]  $($_.hito) ($($_.evidencia)) $($_.detalle)" }) + $extra
    $txt += 'Que se persistió todo el conjunto no lo afirma este script: lo comprueba A12 por identidades.'
    $txt | Set-Content -LiteralPath $rutaTxt -Encoding UTF8
    $txt
}

# El log se delimita desde antes del restablecimiento.
$desdeLog = [DateTimeOffset]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
$antes = Piso
$sinCruce = $false
if ($antes.observado) {
    $objetivo = $antes.ultima
    Hito $antes.hora 'Se leyó la secuencia objetivo' '/jsz, última secuencia de TELEMETRIA' "objetivo $objetivo; piso de confirmación $($antes.piso)"
    $sinCruce = ($antes.piso -ge $objetivo)
}
else {
    $objetivo = $null
    Hito $antes.hora 'Secuencia objetivo sin observación' '/jsz' $antes.motivo
}

$orden = [DateTimeOffset]::Now
Hito $orden 'Orden de restablecimiento' 'reloj de la estación' "docker compose $verbo influxdb"
# Con plazo: un docker compose colgado no deja el script esperando sin fin, y
# el orquestador restablece la base por su cuenta si este script no termina.
$rStart = Nativo-Con-Plazo 'docker' @('compose', '-p', $Proyecto, $verbo, 'influxdb') $PlazoComposeSegundos
$salidaStart = $rStart.salida
$codigoStart = $rStart.codigo
$start = [DateTimeOffset]::Now
if ($rStart.vencido) {
    Hito $start "docker compose $verbo no terminó" 'plazo' "$PlazoComposeSegundos s"
    Escribir @("El restablecimiento no terminó en $PlazoComposeSegundos s: este intento de recuperación no sirve.")
    exit 1
}
if ($codigoStart -ne 0) {
    Hito $start "docker compose $verbo falló" 'código de salida' "código $codigoStart"
    Escribir @("El restablecimiento falló (código $codigoStart): este intento de recuperación no sirve.", ($salidaStart -join ' '))
    exit 1
}

# Arranque efectivo del contenedor. Con start, State.StartedAt tiene que ser
# posterior al de antes del corte; con unpause, el mismo.
$extraArranque = @()
try {
    $influx = Contenedor $Proyecto 'influxdb'
    $arranqueAntes = Ns-De-Docker $influxAntes.State.StartedAt
    $arranque = Ns-De-Docker $influx.State.StartedAt
    if ($Modo -eq 'detener') {
        Hito $start "Volvió docker compose $verbo" 'reloj de la estación' "Status=$($influx.State.Status)"
        if ($arranque -gt $arranqueAntes) {
            $instanteArranque = [DateTimeOffset]::FromUnixTimeMilliseconds([int64][math]::Floor([decimal]$arranque / [decimal]1000000)).ToLocalTime()
            Hito $instanteArranque 'Arrancó el contenedor de InfluxDB' 'docker inspect, State.StartedAt (reloj de Docker)' "$($influx.State.StartedAt)"
        }
        else { $extraArranque += "Arranque del contenedor: sin observación (State.StartedAt no cambió: $($influx.State.StartedAt))." }
    }
    else {
        if ($arranque -eq $arranqueAntes) { $mismo = "el proceso siguió con el mismo arranque ($($influx.State.StartedAt))" }
        else { $mismo = "ATENCIÓN: State.StartedAt cambió de $($influxAntes.State.StartedAt) a $($influx.State.StartedAt)" }
        Hito $start "Volvió docker compose $verbo" 'reloj de la estación' "Status=$($influx.State.Status); $mismo"
    }
}
catch {
    Hito $start "Volvió docker compose $verbo" 'reloj de la estación' ''
    $extraArranque += "Arranque del contenedor: sin observación ($($_.Exception.Message))."
}

$ping = $null; $avance = $null; $alcance = $null; $anterior = $antes; $lecturas = 0; $sinObservacion = 0
$plazo = $orden.AddSeconds($PlazoSegundos)
$proximoSondeo = [DateTimeOffset]::Now
while ([DateTimeOffset]::Now -lt $plazo -and -not ($ping -and ($alcance -or $sinCruce -or $null -eq $objetivo))) {
    if (-not $ping) {
        try {
            $r = Invoke-WebRequest "$InfluxUrl/ping" -UseBasicParsing -TimeoutSec 1
            if ($r.StatusCode -eq 204) { $ping = [DateTimeOffset]::Now }
        }
        catch { }
    }
    if ([DateTimeOffset]::Now -ge $proximoSondeo) {
        $l = Piso
        [pscustomobject]@{ inicio = $l.hora.ToString($formato); fin = $l.fin.ToString($formato); piso_confirmacion = $l.piso; ultima_secuencia = $l.ultima
            observacion = $(if ($l.observado) { 'observado' } else { "sin observación: $($l.motivo)" }) } |
            Export-Csv -LiteralPath $rutaSondeo -Append -NoTypeInformation -Encoding UTF8
        $lecturas++
        if ($l.observado) {
            if (-not $avance -and $antes.observado -and $l.piso -gt $antes.piso) { $avance = @($anterior, $l) }
            if (-not $alcance -and -not $sinCruce -and $null -ne $objetivo -and $l.piso -ge $objetivo) { $alcance = @($anterior, $l) }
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

if ($ping) { Hito $ping 'La base volvió a responder' 'primer 204 de /ping' "$([math]::Round(($ping - $start).TotalMilliseconds)) ms después del retorno de $verbo" }
if ($tel204) { Hito $tel204 'Telemetría volvió a escribirse' 'log de la persistencia (instante de Docker)' 'primer 204 de telemetría desde el último fallo' }
if ($avance) { Hito $avance[1].fin 'Primer avance del piso de confirmación' '/jsz, consumidor persistencia' "de $($antes.piso) a $($avance[1].piso), al fin de esta lectura; la anterior empezó a las $($avance[0].hora.ToString($formato)) ($(Desde-Orden $avance[0].hora) ms desde la orden)" }
if ($alcance) {
    # El instante del hito es el fin de la primera lectura que alcanza el
    # objetivo; la cota inferior, el inicio de la última por debajo.
    $nota = "piso $($alcance[1].piso) >= objetivo $objetivo; el cruce cae entre el inicio de la última lectura por debajo del objetivo, a las $($alcance[0].hora.ToString($formato)) ($(Desde-Orden $alcance[0].hora) ms desde la orden, piso $($alcance[0].piso)), y el fin de la primera que lo alcanza, a las $($alcance[1].fin.ToString($formato)) ($(Desde-Orden $alcance[1].fin) ms desde la orden)"
    Hito $alcance[1].fin 'El consumidor alcanzó la secuencia objetivo' '/jsz, piso de confirmación' $nota
}

$extra = @($extraArranque)
if (-not $ping) { $extra += "La base no respondió /ping dentro de $PlazoSegundos s." }
if ($codigoLog -eq -1) { $extra += "Telemetría volvió a escribirse: sin observación ($motivoLog)." }
elseif ($codigoLog -ne 0) { $extra += "Telemetría volvió a escribirse: sin observación (docker logs falló, código $codigoLog)." }
elseif (-not $tel204) { $extra += 'Telemetría volvió a escribirse: no se encontró en el log el primer 204 de telemetría después del fallo.' }
if (-not $antes.observado) { $extra += "Primer avance del piso y alcance de la secuencia objetivo: sin observación ($($antes.motivo) antes del restablecimiento)." }
elseif ($sinCruce) { $extra += "El piso de confirmación ya estaba en la secuencia objetivo antes de la orden (piso $($antes.piso), objetivo $objetivo): no hay cruce que atribuir a la recuperación." }
elseif (-not $alcance) {
    if ($lecturas -eq $sinObservacion) { $extra += 'Alcance de la secuencia objetivo: sin observación (ninguna lectura del sondeo tuvo los datos).' }
    else { $extra += "El piso de confirmación no alcanzó la secuencia objetivo dentro de $PlazoSegundos s." }
}
if ($sinObservacion -gt 0) { $extra += "Lecturas del sondeo sin observación: $sinObservacion de $lecturas (ver sondeo.csv)." }
Escribir $extra
