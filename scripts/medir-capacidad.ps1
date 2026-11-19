# Mide cuánto crecen los dos streams durante un corte de InfluxDB y comprueba
# si su capacidad cubre el corte máximo de diseño (A4, 4.6: tasa por duración
# del corte por tamaño del evento; A10: corte máximo de 1 h, decisión propia).
#
# Detiene InfluxDB y toma las dos lecturas de la tabla con la base detenida:
# la primera ya dentro del corte y la última antes de restablecerla (después
# el stream se vacía en segundos y el margen saldría falso). Deja InfluxDB
# detenida, para que hitos-corte.ps1 la restablezca observando la recuperación.
#
# Regla: ocupación inicial + 1,10 x crecimiento proyectado para el corte
# <= capacidad. Se informa contra la capacidad desplegada (la que tiene hoy el
# stream) y contra la capacidad candidata (la que se quiere fijar).
#
# La corrida queda inconclusa para dimensionar si falta la lectura de
# rechazos del núcleo a uno de los dos lados de la ventana, si faltó una
# fuente, si InfluxDB volvió antes de la última lectura o si falló un comando
# de Docker que produce evidencia. Hubo rechazos: no sirve para decidir.
#
# Archivos: streams.csv y consumidores.csv (observación cada intervalo),
# capacidad.csv (por stream, las dos lecturas usadas y el cálculo),
# subjects.csv (eventos guardados por fuente en cada lectura, con sus
# instantes), carga.csv (eventos por segundo de cada fuente), nucleo.log (log
# del núcleo alrededor de la ventana) y capacidad.txt (el resultado, en texto).
#
#   .\scripts\medir-capacidad.ps1 -Carpeta $c -Proyecto ensayo-a10-p4 -Minutos 10
param(
    [Parameter(Mandatory)] [string]$Carpeta,
    [Parameter(Mandatory)] [string]$Proyecto,
    [Parameter(Mandatory)] [int]$Minutos,
    [int]$IntervaloSegundos = 10,
    [double]$CorteHoras = 1,
    [double]$Margen = 1.10,
    [long]$CandidataTelemetria = 67108864,
    [long]$CandidataMetricas = 16777216,
    [string[]]$Fuentes = @('modbus-01', 'mqtt-01')
)
. $PSScriptRoot\comun.ps1
Comprobar-Carpeta $Carpeta
Comprobar-Puertos $Proyecto
$rutaS = Archivo $Carpeta 'streams.csv'
$rutaC = Archivo $Carpeta 'consumidores.csv'
$rutaCap = Archivo $Carpeta 'capacidad.csv'
$rutaSub = Archivo $Carpeta 'subjects.csv'
$rutaCarga = Archivo $Carpeta 'carga.csv'
$rutaLog = Archivo $Carpeta 'nucleo.log'
$rutaTxt = Archivo $Carpeta 'capacidad.txt'
$formato = 'yyyy-MM-ddTHH:mm:ss.fffzzz'

if (-not (Contenedor $Proyecto 'influxdb').State.Running) { throw 'InfluxDB tiene que estar corriendo al empezar' }
$nucleo = Contenedor $Proyecto 'nucleo'
$arranqueAntes = $nucleo.State.StartedAt

# Una lectura: estado de los dos streams y eventos guardados por fuente, con
# el instante de cada parte (la consulta por subject tarda unos segundos).
function Lectura([string]$nombre) {
    $o = [pscustomobject]@{ hora = [DateTimeOffset]::Now; streams = @{}; fuentes = @{}; subjects_desde = $null; subjects_hasta = $null }
    foreach ($s in Leer-Jsz) { $o.streams[$s.name] = $s }
    $o.subjects_desde = [DateTimeOffset]::Now
    $salida = Ejecutar-Nativo { docker compose -p $Proyecto --profile verificacion run --rm nats-box nats stream subjects TELEMETRIA --json }
    Exigir-Exito 'La consulta por subject (nats-box)'
    $o.subjects_hasta = [DateTimeOffset]::Now
    $json = $salida | Where-Object { $_ -match '^\s*[{}"]' }
    $subjects = $json | Desde-Json
    foreach ($p in $subjects.PSObject.Properties) { $o.fuentes[$p.Name -replace '^telemetria\.', ''] = [long]$p.Value }
    foreach ($f in $o.fuentes.Keys) {
        [pscustomobject]@{ lectura = $nombre; hora_desde = $o.subjects_desde.ToString($formato); hora_hasta = $o.subjects_hasta.ToString($formato)
            fuente = $f; eventos = $o.fuentes[$f] } | Export-Csv -LiteralPath $rutaSub -Append -NoTypeInformation -Encoding UTF8
    }
    $o
}

$salida = Ejecutar-Nativo { docker compose -p $Proyecto stop influxdb }
Exigir-Exito 'docker compose stop influxdb'
$corte = [DateTimeOffset]::Now
"InfluxDB detenida a las $($corte.ToString('o'))"
$inicio = Lectura 'primera'
Observar-Streams $rutaS $rutaC

$fin = $corte.AddMinutes($Minutos)
while ([DateTimeOffset]::Now -lt $fin) {
    Start-Sleep -Seconds $IntervaloSegundos
    Observar-Streams $rutaS $rutaC
}
$final = Lectura 'ultima'
Observar-Streams $rutaS $rutaC
$influxVolvio = (Contenedor $Proyecto 'influxdb').State.Running

# Rechazos del núcleo: hace falta una lectura del contador a cada lado de la
# ventana. El núcleo escribe sus contadores cada 10 s: se espera a que haya
# una posterior al final y se lee el log desde antes del comienzo.
Start-Sleep -Seconds 12
$desdeLog = $corte.AddSeconds(-30).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
$log = Ejecutar-Nativo { docker logs --timestamps --since $desdeLog $nucleo.Id }
$codigoLog = $LASTEXITCODE
$log | Set-Content -LiteralPath $rutaLog -Encoding UTF8
$arranqueDespues = (Contenedor $Proyecto 'nucleo').State.StartedAt
$lecturasRechazos = @(foreach ($linea in $log) {
        if ($linea -match '^(\S+) .*\brechazos_stream=(\d+)') {
            $t = $Matches[1] -replace '(\.\d{7})\d*Z$', '$1Z'
            [pscustomobject]@{ hora = [DateTimeOffset]::Parse($t, [Globalization.CultureInfo]::InvariantCulture).ToLocalTime(); valor = [long]$Matches[2] }
        }
    })
if ($codigoLog -ne 0) { $rech = [pscustomobject]@{ estado = 'inconcluso'; rechazos = $null; nota = "docker logs falló (código $codigoLog)" } }
else { $rech = Evaluar-Rechazos $lecturasRechazos $inicio.hora $final.hora $arranqueAntes $arranqueDespues }

# Carga por fuente: eventos guardados entre las dos lecturas por subject,
# sobre el tiempo entre los puntos medios de cada consulta.
$medio = { param($o) $o.subjects_desde.AddTicks(($o.subjects_hasta - $o.subjects_desde).Ticks / 2) }
$segFuentes = ((& $medio $final) - (& $medio $inicio)).TotalSeconds
$carga = foreach ($f in $Fuentes) {
    $presente = $inicio.fuentes.ContainsKey($f) -and $final.fuentes.ContainsKey($f)
    $a = $null; $b = $null; $tasa = $null
    if ($presente) { $a = $inicio.fuentes[$f]; $b = $final.fuentes[$f]; $tasa = ($b - $a) / $segFuentes }
    [pscustomobject]@{ fuente = $f; eventos_primera = $a; eventos_ultima = $b; segundos = [string][math]::Round($segFuentes, 3)
        eventos_por_segundo = $(if ($null -ne $tasa) { [string][math]::Round($tasa, 3) } else { 'sin observación' }) }
}
$carga | Export-Csv -LiteralPath $rutaCarga -NoTypeInformation -Encoding UTF8
$faltaFuente = @($carga | Where-Object { $_.eventos_por_segundo -eq 'sin observación' -or [double]$_.eventos_por_segundo -le 0 }).Count -gt 0

$segundos = ($final.hora - $inicio.hora).TotalSeconds
$candidata = @{ TELEMETRIA = $CandidataTelemetria; METRICAS = $CandidataMetricas }
$resultado = foreach ($n in 'TELEMETRIA', 'METRICAS') {
    $a = $inicio.streams[$n]; $b = $final.streams[$n]
    $tasa = ($b.state.bytes - $a.state.bytes) / $segundos
    $desp = Calcular-Capacidad $a.state.bytes $tasa $CorteHoras $Margen ([double]$b.config.max_bytes)
    $cand = Calcular-Capacidad $a.state.bytes $tasa $CorteHoras $Margen ([double]$candidata[$n])
    [pscustomobject]@{
        stream = $n
        hora_primera = $inicio.hora.ToString($formato); bytes_primera = $a.state.bytes; mensajes_primera = $a.state.messages
        hora_ultima = $final.hora.ToString($formato); bytes_ultima = $b.state.bytes; mensajes_ultima = $b.state.messages
        segundos = [string][math]::Round($segundos, 3)
        bytes_por_segundo = [string][math]::Round($tasa, 1)
        bytes_por_mensaje = $(if ($b.state.messages -gt $a.state.messages) { [string][math]::Round(($b.state.bytes - $a.state.bytes) / ($b.state.messages - $a.state.messages), 1) } else { '' })
        crecimiento_proyectado_bytes = [string][math]::Round($desp.crecimiento)
        necesario_bytes = [string][math]::Round($desp.necesario)
        capacidad_desplegada_bytes = [long]$b.config.max_bytes
        cumple_desplegada = $(if ($desp.cumple) { 'si' } else { 'no' })
        libre_desplegada_pct = [string][math]::Round($desp.libre_pct, 1)
        capacidad_candidata_bytes = [long]$candidata[$n]
        cumple_candidata = $(if ($cand.cumple) { 'si' } else { 'no' })
        libre_candidata_pct = [string][math]::Round($cand.libre_pct, 1)
        sobre_la_demanda_candidata_pct = [string][math]::Round($cand.sobre_la_demanda_pct, 1)
    }
}
$resultado | Export-Csv -LiteralPath $rutaCap -NoTypeInformation -Encoding UTF8

$motivos = @()
if ($influxVolvio) { $motivos += 'InfluxDB volvió antes de la última lectura' }
if ($rech.estado -ne 'observado') { $motivos += "rechazos sin observación: $($rech.nota)" }
if ($faltaFuente) { $motivos += 'faltó una fuente o no creció' }
if ($motivos.Count -gt 0) { $veredicto = "Corrida inconclusa para dimensionar: $($motivos -join '; ')." }
elseif ($rech.rechazos -gt 0) { $veredicto = "La corrida no sirve para decidir: hubo rechazos por stream lleno. $($rech.nota)" }
else { $veredicto = 'La corrida sirve para decidir.' }

$txtRech = "Rechazos por stream lleno en el núcleo: "
if ($rech.estado -eq 'observado') { $txtRech += "$($rech.rechazos), entre las lecturas del contador de $($rech.antes.hora.ToString($formato)) y $($rech.despues.hora.ToString($formato)), del mismo arranque del núcleo." }
else { $txtRech += "sin observación ($($rech.nota))." }
$txt = @(
    "Corte de InfluxDB desde $($corte.ToString($formato)); lecturas usadas: $($inicio.hora.ToString($formato)) y $($final.hora.ToString($formato)) ($([string][math]::Round($segundos, 1)) s, las dos con la base detenida)."
    "Regla: ocupación inicial + $([string]$Margen) x crecimiento proyectado para $([string]$CorteHoras) h <= capacidad."
    "Carga observada: " + (($carga | ForEach-Object { "$($_.fuente) $($_.eventos_por_segundo) eventos/s" }) -join '; ') + "."
    $txtRech
    'Ese control mira el núcleo: no acredita por sí solo que METRICAS haya admitido todas sus publicaciones (cada componente cuenta las suyas en metricas_no_publicadas).'
    $veredicto
)
foreach ($r in $resultado) {
    $txt += "$($r.stream): $($r.bytes_por_segundo) B/s; ocupación inicial $($r.bytes_primera) B; crecimiento proyectado $([string][math]::Round([double]$r.crecimiento_proyectado_bytes / 1MB, 2)) MiB; necesario $([string][math]::Round([double]$r.necesario_bytes / 1MB, 2)) MiB. Capacidad desplegada $([string][math]::Round($r.capacidad_desplegada_bytes / 1MB, 2)) MiB: cumple $($r.cumple_desplegada), libre al final $($r.libre_desplegada_pct) %. Capacidad candidata $([string][math]::Round($r.capacidad_candidata_bytes / 1MB, 2)) MiB: cumple $($r.cumple_candidata), libre al final $($r.libre_candidata_pct) % de la capacidad, $($r.sobre_la_demanda_candidata_pct) % por encima de la demanda."
}
$txt += 'InfluxDB sigue detenida: restablecerla con hitos-corte.ps1 sobre la misma carpeta.'
$txt | Set-Content -LiteralPath $rutaTxt -Encoding UTF8
$txt
