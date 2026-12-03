# Analiza una corrida de régimen nominal de A13 solo con archivos de su
# carpeta (no consulta servicios). Contesta tres preguntas, cada una dentro de
# la ventana de medición ("Inicio de la medición" y "Fin de la medición" de
# linea-de-tiempo.csv, reloj de la estación):
#
# 1. Cuántos eventos de telemetría por segundo se procesaron. La carga
#    nominal prevista (-CargaPorFuente), las lecturas leídas por cada
#    adaptador (una lectura es un evento cuando tiene mapeo), los eventos
#    publicados por el núcleo y los escritos por la persistencia. Cada tasa es
#    la diferencia del contador acumulativo entre la primera y la última
#    muestra de la ventana dividida por el tiempo entre esas dos muestras (sus
#    timestamps). Si el componente se reinició dentro de la ventana (cambió
#    arranque), la tasa es "sin observación". El conteo de puntos de
#    telemetria por timestamp dentro de la ventana (influx-telemetria-
#    conteo.csv) es el contraste. Los controles (rechazos, descartes,
#    pendientes, fallos de escritura, reentregas) interpretan la corrida.
#
# 2. Con qué latencia de ingesta, por fuente. La persistencia resume cada
#    10 s lo confirmado desde su toma anterior (cmd/persistencia/latencia.go):
#    la muestra con timestamp p cubre (q, p], con q la toma anterior. Solo
#    entran las muestras cuyo período cae entero dentro de la ventana. Los
#    instantes de las tomas salen de los contadores de la persistencia y de
#    las mismas muestras de latencia (comparten timestamp). Por cada período
#    y fuente se distinguen:
#      - observada: la fuente tiene fila con eventos;
#      - solo excluidas: fila con eventos 0 y excluidas mayor que 0. El
#        período se observó, pero no aporta una latencia válida;
#      - sin muestra de la fuente: la persistencia tomó la muestra (hay
#        contadores en ese instante) y la fuente no tiene fila. La toma no
#        dice cuántos eventos de esa fuente hubo, así que no se afirma que no
#        hubo ninguno (revisión de Codex del paso 1 de A13);
#      - muestra de métricas ausente: dos tomas separadas por más de 15 s;
#        el período de la que sigue se toma como sus últimos 10 s y el resto
#        se cuenta como ausente (redondeo(separación / 10 s) - 1 muestras).
#    Dos coberturas, sobre la misma ventana nominal: la de las tomas de la
#    persistencia (períodos enteros dentro de la ventana) y la de cada fuente
#    (períodos observados o solo excluidas de esa fuente).
#    Se informa la media ponderada por eventos válidos (suma de media x
#    eventos sobre la suma de eventos; exacta salvo el truncado a ns de cada
#    media), el máximo observado y una síntesis de los p95 por ventana
#    (mínimo, mediana y máximo): no es un p95 de la corrida, porque los
#    percentiles de ventanas distintas no se combinan.
#
# 3. Cuánto consumió cada componente frente a su cuota efectiva
#    (contenedores.csv). Del muestreo (recursos.csv): solo las tomas que
#    empiezan y terminan dentro de la ventana (hora y hora_fin); las que
#    cruzan un borde se cuentan aparte. CPU y memoria medias y máximas por
#    contenedor, y el pico conjunto de los seis del middleware: la suma de los
#    seis en cada toma completa (los seis corriendo con dato), el máximo. Del
#    cgroup (cgroup-inicio.csv y cgroup-fin.csv), sobre su propio intervalo:
#    el que va de la lectura externa de inicio a la de fin, que empiezan unos
#    segundos después de cada marca y no coinciden con la ventana nominal.
#    CPU media por contenedor (incremento de cpuacct.usage sobre el tiempo de
#    /proc/uptime entre las dos lecturas, solo si son del mismo contenedor y
#    del mismo arranque), períodos frenados por la cuota, encuentros con el
#    límite de memoria (failcnt), terminaciones por OOM (oom_kill) y el
#    máximo histórico de memoria en cada lectura. Si ese máximo subió, es el
#    "máximo alcanzado entre las dos lecturas del cgroup"; si quedó igual,
#    entre las dos lecturas no se superó el máximo histórico inicial, y los
#    dos valores iguales no dicen cuál fue el pico de ese intervalo. Para la
#    ventana nominal vale el máximo muestreado de docker stats.
#
# Una observación que falta nunca es un cero: queda "sin observación" con su
# motivo y en regimen-ausencias.csv. Si falta un número de las tres
# preguntas, el estado es INCONCLUSO con el motivo.
#
# Archivos: regimen-tasas.csv, regimen-latencia.csv,
# regimen-latencia-ventanas.csv, regimen-recursos.csv, regimen-ausencias.csv
# y regimen.txt (el resumen).
#
#   .\scripts\analizar-regimen.ps1 -Carpeta $c
param(
    [Parameter(Mandatory)] [string]$Carpeta,
    # Carga nominal de A8: cada simulador da 30 lecturas por segundo.
    [string]$CargaPorFuente = 'modbus-01=30,mqtt-01=30'
)
. $PSScriptRoot\comun.ps1
Comprobar-Carpeta $Carpeta
$salidas = @{}
foreach ($n in 'regimen-tasas.csv', 'regimen-latencia.csv', 'regimen-latencia-ventanas.csv', 'regimen-recursos.csv', 'regimen-ausencias.csv', 'regimen.txt') { $salidas[$n] = Archivo $Carpeta $n }

$Middleware = @('nats', 'influxdb', 'adaptador-modbus', 'adaptador-mqtt', 'nucleo', 'persistencia')
$PresupuestoMemoria = 672MB
$PresupuestoCpu = 2.0
# Los diccionarios ordenados se indexan con [string]: en PowerShell 5.1, una
# clave tomada de .Keys llega envuelta y el indexador intenta un entero.
$Adaptadores = [ordered]@{ 'modbus-01' = 'adaptador-modbus-01'; 'mqtt-01' = 'adaptador-mqtt-01' }
$Seg = [double]1e9
$TolHueco = [int64]15 * 1000000000
$Periodo = [int64]10 * 1000000000

function Leer([string]$Nombre, [switch]$Opcional) {
    $ruta = Join-Path $Carpeta $Nombre
    if (-not (Test-Path -LiteralPath $ruta)) { if ($Opcional) { return $null } throw "Falta $Nombre" }
    @(Import-Csv -LiteralPath $ruta -Encoding UTF8)
}
function Real([string]$Texto) { [double]::Parse($Texto, [Globalization.NumberStyles]::Float, $Invariante) }
function Redondear($Valor, [int]$Decimales) { Texto-Real ([Math]::Round([double]$Valor, $Decimales)) }
function MiB($Bytes) { Redondear ([double]$Bytes / 1MB) 1 }
function Mediana([double[]]$v) {
    $o = @($v | Sort-Object)
    if ($o.Count -eq 0) { return $null }
    if ($o.Count % 2 -eq 1) { return $o[($o.Count - 1) / 2] }
    ($o[$o.Count / 2 - 1] + $o[$o.Count / 2]) / 2
}

$inconcluso = New-Object System.Collections.Generic.List[string]
$ausencias = New-Object System.Collections.Generic.List[object]
function Ausencia([string]$Que, [string]$Serie, [int64]$Desde, [int64]$Hasta, $Cantidad, [string]$Detalle) {
    $ausencias.Add([pscustomobject]@{ que = $Que; serie = $Serie; desde = Hora-De-Ns $Desde; hasta = Hora-De-Ns $Hasta; cantidad = [string]$Cantidad; detalle = $Detalle })
}

# Ventana de medición.
$linea = Join-Path $Carpeta 'linea-de-tiempo.csv'
$inicio = [int64](Fila-Unica $linea 'evento' 'Inicio de la medición').ns
$fin = [int64](Fila-Unica $linea 'evento' 'Fin de la medición').ns
if ($fin -le $inicio) { throw 'El fin de la medición no es posterior al inicio' }
$duracionVentana = ($fin - $inicio) / $Seg

$carga = [ordered]@{}
foreach ($p in $CargaPorFuente.Split(',')) { $kv = $p.Split('='); $carga[$kv[0].Trim()] = Real $kv[1].Trim() }

# ---------------------------------------------------------------------------
# 1. Contadores: series y tasas.
$series = @{}
foreach ($f in (Leer 'influx-contadores.csv')) {
    $clave = $f.componente
    if ($f.stream) { $clave = "$($f.componente)|$($f.stream)" }
    if (-not $series.ContainsKey($clave)) { $series[$clave] = New-Object System.Collections.Generic.List[object] }
    $series[$clave].Add($f)
}
foreach ($k in @($series.Keys)) { $series[$k] = @($series[$k] | Sort-Object { [int64]$_.hora_ns }) }

# Muestras de una serie dentro de la ventana, con sus huecos. Devuelve la
# primera y la última muestra, o el motivo por el que no hay tasa.
function Serie-En-Ventana([string]$Clave) {
    $r = [pscustomobject]@{ clave = $Clave; a = $null; b = $null; muestras = @(); motivo = ''; cobertura = 0.0; ausentes = 0 }
    if (-not $series.ContainsKey($Clave)) { $r.motivo = 'sin observación: la serie no tiene muestras'; Ausencia 'serie de contadores' $Clave $inicio $fin ([Math]::Round(($fin - $inicio) / $Periodo)) 'sin muestras en la ventana'; return $r }
    $w = @($series[$Clave] | Where-Object { [int64]$_.hora_ns -ge $inicio -and [int64]$_.hora_ns -le $fin })
    $r.muestras = $w
    $puntos = @($inicio) + @($w | ForEach-Object { [int64]$_.hora_ns }) + @($fin)
    for ($i = 1; $i -lt $puntos.Count; $i++) {
        $sep = $puntos[$i] - $puntos[$i - 1]
        if ($sep -gt $TolHueco) {
            $n = [Math]::Max(1, [Math]::Round($sep / $Periodo) - 1)
            $r.ausentes += $n
            Ausencia 'muestra de contadores' $Clave $puntos[$i - 1] $puntos[$i] $n "dos observaciones separadas por $(Redondear ($sep / $Seg) 1) s (los bordes de la ventana cuentan como observación)"
        }
    }
    if ($w.Count -lt 2) { $r.motivo = "sin observación: $($w.Count) muestras en la ventana"; return $r }
    $arranques = @($w | ForEach-Object { $_.arranque } | Sort-Object -Unique)
    if ($arranques.Count -ne 1) { $r.motivo = "sin observación: el componente se reinició en la ventana ($($arranques.Count) arranques)"; return $r }
    $r.a = $w[0]; $r.b = $w[$w.Count - 1]
    $r.cobertura = ([int64]$r.b.hora_ns - [int64]$r.a.hora_ns) / [double]($fin - $inicio)
    $r
}

$tasas = New-Object System.Collections.Generic.List[object]
function Tasa($S, [string]$Etapa, [string]$Fuente, [string]$Campo, [string]$Unidad) {
    $fila = [ordered]@{ etapa = $Etapa; fuente = $Fuente; serie = $S.clave; campo = $Campo; unidad = $Unidad; desde = ''; hasta = ''; segundos = ''; cobertura_pct = ''; incremento = ''; por_segundo = ''; minimo_entre_muestras = ''; maximo_entre_muestras = ''; nota = '' }
    if (-not $S.a) { $fila.nota = $S.motivo; $tasas.Add([pscustomobject]$fila); return $null }
    if ($S.a.$Campo -eq '' -or $S.b.$Campo -eq '' -or $null -eq $S.a.$Campo -or $null -eq $S.b.$Campo) { $fila.nota = "sin observación: falta el campo $Campo"; $tasas.Add([pscustomobject]$fila); return $null }
    $segundos = ([int64]$S.b.hora_ns - [int64]$S.a.hora_ns) / $Seg
    $inc = [int64]$S.b.$Campo - [int64]$S.a.$Campo
    $parciales = @()
    for ($i = 1; $i -lt $S.muestras.Count; $i++) {
        $m0 = $S.muestras[$i - 1]; $m1 = $S.muestras[$i]
        if ($m0.$Campo -eq '' -or $m1.$Campo -eq '') { continue }
        $parciales += ([int64]$m1.$Campo - [int64]$m0.$Campo) / (([int64]$m1.hora_ns - [int64]$m0.hora_ns) / $Seg)
    }
    $fila.desde = Hora-De-Ns ([int64]$S.a.hora_ns); $fila.hasta = Hora-De-Ns ([int64]$S.b.hora_ns)
    $fila.segundos = Redondear $segundos 3; $fila.cobertura_pct = Redondear (100 * $S.cobertura) 2
    $fila.incremento = [string]$inc; $fila.por_segundo = Redondear ($inc / $segundos) 3
    if ($parciales.Count -gt 0) { $fila.minimo_entre_muestras = Redondear (($parciales | Measure-Object -Minimum).Minimum) 2; $fila.maximo_entre_muestras = Redondear (($parciales | Measure-Object -Maximum).Maximum) 2 }
    if ($S.ausentes -gt 0) { $fila.nota = "$($S.ausentes) muestras ausentes en la ventana (el contador es acumulativo: la tasa no cambia)" }
    $tasas.Add([pscustomobject]$fila)
    [pscustomobject]@{ incremento = $inc; segundos = $segundos; por_segundo = $inc / $segundos }
}

$sAd = @{}
foreach ($fu in $Adaptadores.Keys) { $sAd[$fu] = Serie-En-Ventana $Adaptadores[[string]$fu] }
$sNuc = Serie-En-Ventana 'nucleo'
$sPer = Serie-En-Ventana 'persistencia|telemetria'
$sPerMet = Serie-En-Ventana 'persistencia|metricas'

foreach ($fu in $carga.Keys) {
    $tasas.Add([pscustomobject][ordered]@{ etapa = 'prevista'; fuente = $fu; serie = ''; campo = ''; unidad = 'eventos/s'; desde = ''; hasta = ''; segundos = ''; cobertura_pct = ''; incremento = ''; por_segundo = Redondear $carga[[string]$fu] 3; minimo_entre_muestras = ''; maximo_entre_muestras = ''; nota = 'carga nominal de A8' })
}
$leidas = @{}
foreach ($fu in $Adaptadores.Keys) {
    $leidas[$fu] = Tasa $sAd[$fu] 'adaptador' $fu 'leidas' 'lecturas/s'
    [void](Tasa $sAd[$fu] 'adaptador' $fu 'enviadas' 'lecturas/s')
}
$recibidasNucleo = Tasa $sNuc 'nucleo' '' 'recibidas' 'lecturas/s'
$publicadas = Tasa $sNuc 'nucleo' '' 'publicadas' 'eventos/s'
$escritos = Tasa $sPer 'persistencia' '' 'escritos' 'eventos/s'

$conteo = Leer 'influx-telemetria-conteo.csv'
$puntosInflux = @{}
foreach ($fu in $carga.Keys) {
    $c = @($conteo | Where-Object { $_.fuente -ceq $fu })
    $fila = [ordered]@{ etapa = 'influxdb'; fuente = $fu; serie = 'telemetria'; campo = 'puntos por timestamp'; unidad = 'eventos/s'; desde = Hora-De-Ns $inicio; hasta = Hora-De-Ns $fin; segundos = Redondear $duracionVentana 3; cobertura_pct = '100'; incremento = ''; por_segundo = ''; minimo_entre_muestras = ''; maximo_entre_muestras = ''; nota = 'contraste: timestamps del reloj de Docker frente a la ventana del de la estación' }
    if ($c.Count -eq 1) { $puntosInflux[$fu] = [int64]$c[0].puntos; $fila.incremento = $c[0].puntos; $fila.por_segundo = Redondear ([int64]$c[0].puntos / $duracionVentana) 3 }
    else { $fila.nota = 'sin observación: no hay puntos de esta fuente en la ventana'; $inconcluso.Add("sin puntos de telemetria de $fu en la ventana") }
    $tasas.Add([pscustomobject]$fila)
}
foreach ($par in @(@('adaptador', $leidas['modbus-01']), @('adaptador', $leidas['mqtt-01']), @('núcleo', $publicadas), @('persistencia', $escritos))) {
    if ($null -eq $par[1]) { $inconcluso.Add("tasa sin observación en $($par[0]) (regimen-tasas.csv)") }
}

# Controles: incrementos en la ventana y máximos instantáneos.
$controles = New-Object System.Collections.Generic.List[string]
function Control($S, [string]$Campo) {
    if (-not $S.a) { $controles.Add("$($S.clave) $Campo`: $($S.motivo)"); return }
    if ($S.a.$Campo -eq '' -or $S.b.$Campo -eq '') { $controles.Add("$($S.clave) $Campo`: sin observación (falta el campo)"); return }
    $inc = [int64]$S.b.$Campo - [int64]$S.a.$Campo
    $controles.Add("$($S.clave) $Campo`: +$inc")
}
foreach ($fu in $Adaptadores.Keys) {
    foreach ($c in 'rechazadas', 'descartadas', 'metricas_no_publicadas') { Control $sAd[$fu] $c }
    if ($fu -eq 'modbus-01') { Control $sAd[$fu] 'consultas_fallidas' }
    $pend = @($sAd[$fu].muestras | Where-Object { $_.pendientes -ne '' } | ForEach-Object { [int64]$_.pendientes })
    if ($pend.Count -gt 0) { $controles.Add("$($Adaptadores[[string]$fu]) pendientes: máximo $(($pend | Measure-Object -Maximum).Maximum) en $($pend.Count) muestras (instantáneo)") }
    else { $controles.Add("$($Adaptadores[[string]$fu]) pendientes: sin observación") }
}
foreach ($c in 'rechazadas', 'rechazos_stream', 'fallos_publicacion', 'duplicadas', 'metricas_no_publicadas') { Control $sNuc $c }
foreach ($c in 'escrituras_fallidas', 'reentregas', 'rechazos_influx', 'rechazos_genericos', 'terminados', 'errores_confirmacion', 'metricas_no_publicadas') { Control $sPer $c }
foreach ($c in 'escritos', 'escrituras_fallidas') { Control $sPerMet $c }
$consumidores = Leer 'consumidores.csv' -Opcional
if ($consumidores) {
    $cw = @($consumidores | Where-Object { $_.stream -ceq 'TELEMETRIA' -and $_.consumidor -ceq 'persistencia' } | Where-Object { $n = Ns-De-Hora $_.hora; $n -ge $inicio -and $n -le $fin })
    if ($cw.Count -gt 0) {
        $controles.Add("consumidor persistencia de TELEMETRIA (/jsz, $($cw.Count) observaciones): pendientes máximo $(($cw | ForEach-Object { [int64]$_.pendientes } | Measure-Object -Maximum).Maximum), sin confirmar máximo $(($cw | ForEach-Object { [int64]$_.sin_confirmar } | Measure-Object -Maximum).Maximum)")
    } else { $controles.Add('consumidor persistencia de TELEMETRIA: sin observación en la ventana') }
} else { $controles.Add('consumidor persistencia de TELEMETRIA: sin observación (falta consumidores.csv)') }

# ---------------------------------------------------------------------------
# 2. Latencia por fuente.
$latFilas = Leer 'influx-latencia.csv'
$lat = @{}
foreach ($f in $latFilas) { $lat["$($f.fuente)|$($f.hora_ns)"] = $f }
$arranquePer = @{}
$tomas = New-Object 'System.Collections.Generic.SortedSet[int64]'
if ($series.ContainsKey('persistencia|telemetria')) {
    foreach ($m in $series['persistencia|telemetria']) { [void]$tomas.Add([int64]$m.hora_ns); $arranquePer[[int64]$m.hora_ns] = $m.arranque }
}
foreach ($f in $latFilas) { [void]$tomas.Add([int64]$f.hora_ns) }
$tomas = @($tomas)

$ventanas = New-Object System.Collections.Generic.List[object]
$cubierto = [int64]0
$ausentesLat = 0
for ($i = 1; $i -lt $tomas.Count; $i++) {
    $q = $tomas[$i - 1]; $p = $tomas[$i]
    if ($p -gt $fin) { break }
    $desde = $q
    $tipoInicio = 'toma anterior'
    if ($p - $q -gt $TolHueco) {
        $desde = $p - $Periodo
        $tipoInicio = 'aproximado (toma anterior ausente)'
        if ($desde -gt $inicio) {
            $n = [Math]::Max(1, [Math]::Round(($p - $q) / $Periodo) - 1)
            $d0 = [Math]::Max($q, $inicio)
            Ausencia 'muestra de métricas de la persistencia' 'latencia' $d0 $desde $n "tomas separadas por $(Redondear (($p - $q) / $Seg) 1) s"
            $ausentesLat += $n
        }
    }
    if ($desde -lt $inicio) { continue }
    $reinicio = $arranquePer.ContainsKey($q) -and $arranquePer.ContainsKey($p) -and $arranquePer[$q] -cne $arranquePer[$p]
    if ($reinicio) { Ausencia 'período de latencia' 'latencia' $q $p 1 'la persistencia se reinició entre las dos tomas'; continue }
    $cubierto += $p - $desde
    foreach ($fu in $carga.Keys) {
        $f = $lat["$fu|$p"]
        $v = [ordered]@{ fuente = $fu; desde = Hora-De-Ns $desde; hasta = Hora-De-Ns $p; segundos = Redondear (($p - $desde) / $Seg) 3; duracion_ns = [string]($p - $desde); inicio_del_periodo = $tipoInicio; estado = ''; eventos = ''; excluidas = ''; media_ns = ''; p50_ns = ''; p95_ns = ''; max_ns = '' }
        if (-not $f) {
            $v.estado = 'sin muestra de la fuente'
            Ausencia 'muestra de latencia de la fuente' "latencia $fu" $desde $p 1 'la persistencia tomó la muestra y la fuente no tiene fila: no se sabe cuántos eventos de la fuente hubo'
        }
        else {
            $v.eventos = $f.eventos; $v.excluidas = $f.excluidas
            if ([int64]$f.eventos -gt 0) { $v.estado = 'observada'; $v.media_ns = $f.media_ns; $v.p50_ns = $f.p50_ns; $v.p95_ns = $f.p95_ns; $v.max_ns = $f.max_ns }
            else { $v.estado = 'solo excluidas' }
        }
        $ventanas.Add([pscustomobject]$v)
    }
}
$coberturaLat = $cubierto / [double]($fin - $inicio)

$latResumen = foreach ($fu in $carga.Keys) {
    $vs = @($ventanas | Where-Object { $_.fuente -ceq $fu })
    $obs = @($vs | Where-Object { $_.estado -ceq 'observada' })
    $cubiertoFuente = [int64](($vs | Where-Object { $_.estado -ceq 'observada' -or $_.estado -ceq 'solo excluidas' } | ForEach-Object { [int64]$_.duracion_ns } | Measure-Object -Sum).Sum)
    $r = [ordered]@{ fuente = $fu; ventanas = $vs.Count; observadas = $obs.Count; sin_muestra_de_la_fuente = @($vs | Where-Object { $_.estado -ceq 'sin muestra de la fuente' }).Count
        solo_excluidas = @($vs | Where-Object { $_.estado -ceq 'solo excluidas' }).Count; muestras_ausentes = $ausentesLat
        ventana_nominal_s = Redondear $duracionVentana 3; tomas_persistencia_s = Redondear ($cubierto / $Seg) 3; tomas_persistencia_pct = Redondear (100 * $coberturaLat) 2
        cobertura_fuente_s = Redondear ($cubiertoFuente / $Seg) 3; cobertura_fuente_pct = Redondear (100 * $cubiertoFuente / [double]($fin - $inicio)) 2
        eventos_validos = ''; excluidas = ''; media_ponderada_ms = ''; maximo_ms = ''; maximo_en = ''; p95_por_ventana_min_ms = ''; p95_por_ventana_mediana_ms = ''; p95_por_ventana_max_ms = ''; p50_por_ventana_mediana_ms = ''; nota = '' }
    $r.excluidas = [string](($vs | Where-Object { $_.excluidas -ne '' } | ForEach-Object { [int64]$_.excluidas } | Measure-Object -Sum).Sum)
    if ($obs.Count -eq 0) { $r.nota = 'sin observación: ninguna ventana con eventos'; $inconcluso.Add("latencia de $fu sin ventanas observadas") }
    else {
        $suma = [decimal]0; $eventos = [int64]0; $max = [int64]-1; $maxEn = ''
        foreach ($o in $obs) {
            $suma += [decimal]$o.media_ns * [decimal]$o.eventos; $eventos += [int64]$o.eventos
            if ([int64]$o.max_ns -gt $max) { $max = [int64]$o.max_ns; $maxEn = "$($o.desde) a $($o.hasta)" }
        }
        $p95 = @($obs | ForEach-Object { [double]$_.p95_ns / 1e6 })
        $r.eventos_validos = [string]$eventos
        $r.media_ponderada_ms = Redondear ([double]($suma / [decimal]$eventos) / 1e6) 3
        $r.maximo_ms = Redondear ($max / 1e6) 3; $r.maximo_en = $maxEn
        $r.p95_por_ventana_min_ms = Redondear (($p95 | Measure-Object -Minimum).Minimum) 3
        $r.p95_por_ventana_mediana_ms = Redondear (Mediana $p95) 3
        $r.p95_por_ventana_max_ms = Redondear (($p95 | Measure-Object -Maximum).Maximum) 3
        $r.p50_por_ventana_mediana_ms = Redondear (Mediana @($obs | ForEach-Object { [double]$_.p50_ns / 1e6 })) 3
    }
    [pscustomobject]$r
}

# ---------------------------------------------------------------------------
# 3. Recursos frente a la cuota.
$limites = @{}
foreach ($c in (Leer 'contenedores.csv')) { $limites[$c.servicio] = $c }
$rec = Leer 'recursos.csv'
$conFin = $rec.Count -gt 0 -and ($rec[0].PSObject.Properties.Name -contains 'hora_fin')
$tomasRec = @{}
$cruzan = 0
foreach ($f in $rec) {
    $h0 = Ns-De-Hora $f.hora
    $h1 = $h0
    if ($conFin -and $f.hora_fin) { $h1 = Ns-De-Hora $f.hora_fin }
    if ($h1 -lt $inicio -or $h0 -gt $fin) { continue }
    if ($h0 -lt $inicio -or $h1 -gt $fin) { if (-not $tomasRec.ContainsKey("x$($f.hora)")) { $cruzan++; $tomasRec["x$($f.hora)"] = $null }; continue }
    if (-not $tomasRec.ContainsKey($f.hora)) { $tomasRec[$f.hora] = New-Object System.Collections.Generic.List[object] }
    $tomasRec[$f.hora].Add($f)
}
$horasTomas = @($tomasRec.Keys | Where-Object { -not $_.StartsWith('x') } | Sort-Object { Ns-De-Hora $_ })
$ausentesRec = @()
$aus = Leer 'muestras-ausentes.csv' -Opcional
if ($aus) { $ausentesRec = @($aus | Where-Object { $n = Ns-De-Hora $_.hora; $n -ge $inicio -and $n -le $fin }) }
foreach ($a in $ausentesRec) { Ausencia 'toma de docker stats' 'recursos' (Ns-De-Hora $a.hora) (Ns-De-Hora $a.hora) 1 $a.causa }
if (-not $conFin) { Ausencia 'hora de fin de las tomas' 'recursos' $inicio $fin '' 'recursos.csv sin hora_fin: cada toma se ubica por su hora de pedido' }
$separaciones = @()
for ($i = 1; $i -lt $horasTomas.Count; $i++) { $separaciones += ((Ns-De-Hora $horasTomas[$i]) - (Ns-De-Hora $horasTomas[$i - 1])) / $Seg }

function Valida($f) { $f.estado -ceq 'running' -and $f.memoria_bytes -ne '' -and $f.cpu_pct_100_es_un_nucleo -ne '' }
$completas = New-Object System.Collections.Generic.List[object]
$incompletas = 0
foreach ($h in $horasTomas) {
    $porServ = @{}
    foreach ($f in $tomasRec[$h]) { $porServ[$f.servicio] = $f }
    $faltan = @($Middleware | Where-Object { -not $porServ.ContainsKey($_) -or -not (Valida $porServ[$_]) })
    if ($faltan.Count -gt 0) { $incompletas++; Ausencia 'toma incompleta' 'recursos' (Ns-De-Hora $h) (Ns-De-Hora $h) $faltan.Count "sin dato de $($faltan -join ', ')"; continue }
    $mem = [double]0; $cpu = [double]0
    foreach ($s in $Middleware) { $mem += [double]$porServ[$s].memoria_bytes; $cpu += Real $porServ[$s].cpu_pct_100_es_un_nucleo }
    $completas.Add([pscustomobject]@{ hora = $h; memoria = $mem; cpu = $cpu / 100 })
}

$cgI = @{}; $cgF = @{}
foreach ($f in (Leer 'cgroup-inicio.csv' -Opcional)) { if ($f) { $cgI[$f.servicio] = $f } }
foreach ($f in (Leer 'cgroup-fin.csv' -Opcional)) { if ($f) { $cgF[$f.servicio] = $f } }

$recursos = foreach ($s in ($Middleware + 'grafana')) {
    $l = $limites[$s]
    $cuotaCpu = $null; $limMem = $null
    if ($l -and [double]$l.cpu_nucleos -gt 0) { $cuotaCpu = Real $l.cpu_nucleos }
    if ($l -and [int64]$l.memoria_bytes -gt 0) { $limMem = [int64]$l.memoria_bytes }
    $filas = @($horasTomas | ForEach-Object { $tomasRec[$_] | Where-Object { $_.servicio -ceq $s } } | Where-Object { Valida $_ })
    $r = [ordered]@{ servicio = $s; grupo = $(if ($s -eq 'grafana') { 'aparte' } else { 'middleware' }); cuota_cpu_nucleos = $(if ($cuotaCpu) { Redondear $cuotaCpu 2 } else { 'sin límite' }); limite_memoria_mib = $(if ($limMem) { MiB $limMem } else { 'sin límite' })
        tomas = $filas.Count; cpu_media_muestreada_nucleos = ''; cpu_max_muestreada_nucleos = ''; memoria_media_muestreada_mib = ''; memoria_max_muestreada_mib = ''; memoria_max_muestreada_pct_limite = ''
        cgroup_desde = ''; cgroup_hasta = ''; cgroup_intervalo_s = ''; cgroup_cpu_media_nucleos = ''; cgroup_cpu_media_pct_cuota = ''; periodos_frenados_pct = ''; tiempo_frenado_s = ''
        memoria_max_historica_inicio_mib = ''; memoria_max_historica_fin_mib = ''; memoria_max_entre_lecturas_cgroup = ''; encuentros_con_el_limite = ''; oom_kill = ''; nota = '' }
    if ($filas.Count -gt 0) {
        $cpus = @($filas | ForEach-Object { (Real $_.cpu_pct_100_es_un_nucleo) / 100 })
        $mems = @($filas | ForEach-Object { [double]$_.memoria_bytes })
        $r.cpu_media_muestreada_nucleos = Redondear (($cpus | Measure-Object -Average).Average) 4
        $r.cpu_max_muestreada_nucleos = Redondear (($cpus | Measure-Object -Maximum).Maximum) 4
        $r.memoria_media_muestreada_mib = MiB (($mems | Measure-Object -Average).Average)
        $mx = ($mems | Measure-Object -Maximum).Maximum
        $r.memoria_max_muestreada_mib = MiB $mx
        if ($limMem) { $r.memoria_max_muestreada_pct_limite = Redondear (100 * $mx / $limMem) 1 }
    } else { $r.nota = 'sin tomas válidas en la ventana; ' }
    $i = $cgI[$s]; $f = $cgF[$s]
    if (-not $i -or -not $f) { $r.nota += 'cgroup: sin observación (falta la lectura de inicio o de fin)' }
    elseif ($i.estado -cne 'observado' -or $f.estado -cne 'observado') { $r.nota += "cgroup: sin observación (inicio: $($i.estado); fin: $($f.estado))" }
    elseif ($i.contenedor_id -cne $f.contenedor_id -or $i.iniciado -cne $f.iniciado) { $r.nota += 'cgroup: sin observación (las dos lecturas no son del mismo contenedor y arranque)' }
    else {
        $dt = ((Real $f.uptime_antes) + (Real $f.uptime_despues)) / 2 - ((Real $i.uptime_antes) + (Real $i.uptime_despues)) / 2
        $cpuMedia = ([int64]$f.cpuacct_usage - [int64]$i.cpuacct_usage) / $Seg / $dt
        $r.cgroup_desde = $i.hora_antes; $r.cgroup_hasta = $f.hora_despues
        $r.cgroup_intervalo_s = Redondear $dt 2
        $r.cgroup_cpu_media_nucleos = Redondear $cpuMedia 4
        $cuotaCg = $null
        if ([int64]$f.cfs_quota_us -gt 0) { $cuotaCg = [double]$f.cfs_quota_us / [double]$f.cfs_period_us; $r.cgroup_cpu_media_pct_cuota = Redondear (100 * $cpuMedia / $cuotaCg) 1 }
        $dPer = [int64]$f.cpu_nr_periods - [int64]$i.cpu_nr_periods
        if ($dPer -gt 0) { $r.periodos_frenados_pct = Redondear (100 * ([int64]$f.cpu_nr_throttled - [int64]$i.cpu_nr_throttled) / $dPer) 2 }
        else { $r.periodos_frenados_pct = 'sin períodos de cuota' }
        $r.tiempo_frenado_s = Redondear (([int64]$f.cpu_throttled_time - [int64]$i.cpu_throttled_time) / $Seg) 3
        $r.memoria_max_historica_inicio_mib = MiB ([int64]$i.mem_max_usage_in_bytes)
        $r.memoria_max_historica_fin_mib = MiB ([int64]$f.mem_max_usage_in_bytes)
        if ([int64]$f.mem_max_usage_in_bytes -gt [int64]$i.mem_max_usage_in_bytes) { $r.memoria_max_entre_lecturas_cgroup = "$(MiB ([int64]$f.mem_max_usage_in_bytes)) MiB: máximo alcanzado entre las dos lecturas del cgroup" }
        else { $r.memoria_max_entre_lecturas_cgroup = "entre las dos lecturas no se superó el máximo histórico inicial de $(MiB ([int64]$i.mem_max_usage_in_bytes)) MiB; los dos valores iguales no permiten determinar el pico de ese intervalo" }
        $r.encuentros_con_el_limite = [string]([int64]$f.mem_failcnt - [int64]$i.mem_failcnt)
        $r.oom_kill = [string]([int64]$f.oom_oom_kill - [int64]$i.oom_oom_kill)
        if ($limMem -and [int64]$f.mem_limit_in_bytes -ne $limMem) { $r.nota += "cgroup: límite de memoria $($f.mem_limit_in_bytes) distinto del efectivo de Docker; " }
        if ($cuotaCpu -and $cuotaCg -and [Math]::Abs($cuotaCg - $cuotaCpu) -gt 1e-9) { $r.nota += "cgroup: cuota $cuotaCg distinta de la efectiva de Docker; " }
    }
    if ($s -ne 'grafana' -and $r.cgroup_cpu_media_nucleos -eq '') { $inconcluso.Add("CPU del cgroup sin observación en $s") }
    if ($s -ne 'grafana' -and $filas.Count -eq 0) { $inconcluso.Add("sin tomas de docker stats válidas de $s en la ventana") }
    [pscustomobject]$r
}
if ($completas.Count -eq 0) { $inconcluso.Add('ninguna toma completa de los seis contenedores del middleware') }

# ---------------------------------------------------------------------------
# Archivos.
$tasas | Export-Csv -LiteralPath $salidas['regimen-tasas.csv'] -NoTypeInformation -Encoding UTF8
@($latResumen) | Export-Csv -LiteralPath $salidas['regimen-latencia.csv'] -NoTypeInformation -Encoding UTF8
if ($ventanas.Count -gt 0) { $ventanas | Export-Csv -LiteralPath $salidas['regimen-latencia-ventanas.csv'] -NoTypeInformation -Encoding UTF8 }
else { '"fuente","desde","hasta","segundos","duracion_ns","inicio_del_periodo","estado","eventos","excluidas","media_ns","p50_ns","p95_ns","max_ns"' | Set-Content -LiteralPath $salidas['regimen-latencia-ventanas.csv'] -Encoding UTF8 }
@($recursos) | Export-Csv -LiteralPath $salidas['regimen-recursos.csv'] -NoTypeInformation -Encoding UTF8
if ($ausencias.Count -gt 0) { $ausencias | Export-Csv -LiteralPath $salidas['regimen-ausencias.csv'] -NoTypeInformation -Encoding UTF8 }
else { '"que","serie","desde","hasta","cantidad","detalle"' | Set-Content -LiteralPath $salidas['regimen-ausencias.csv'] -Encoding UTF8 }

$t = New-Object System.Collections.Generic.List[string]
$estado = 'observado'
if ($inconcluso.Count -gt 0) { $estado = "INCONCLUSO: $($inconcluso -join '; ')" }
$t.Add("estado: $estado")
$t.Add("ventana de medición: $(Hora-De-Ns $inicio) a $(Hora-De-Ns $fin) ($(Redondear $duracionVentana 3) s, reloj de la estación)")
$t.Add('')
$t.Add('1. Eventos de telemetría por segundo (diferencia de contadores sobre el tiempo entre la primera y la última muestra de la ventana)')
$total = ($carga.Values | Measure-Object -Sum).Sum
$t.Add("  prevista: $(Redondear $total 3) ($(@($carga.Keys | ForEach-Object { "$_ $(Redondear $carga[[string]$_] 3)" }) -join ', '))")
foreach ($x in $tasas) {
    if ($x.etapa -eq 'prevista') { continue }
    if ($x.campo -notin 'leidas', 'publicadas', 'escritos', 'puntos por timestamp') { continue }
    $quien = "$($x.etapa) $($x.fuente)".Trim()
    if ($x.por_segundo -eq '') { $t.Add("  $quien $($x.campo): $($x.nota)"); continue }
    $t.Add("  $quien $($x.campo): $($x.por_segundo) $($x.unidad) (incremento $($x.incremento) en $($x.segundos) s, cobertura $($x.cobertura_pct) %$(if ($x.minimo_entre_muestras -ne '') { ", entre muestras de $($x.minimo_entre_muestras) a $($x.maximo_entre_muestras)" }))$(if ($x.nota -and $x.etapa -ne 'influxdb') { "; $($x.nota)" })")
}
$t.Add('  controles (incremento en la ventana o máximo instantáneo):')
foreach ($c in $controles) { $t.Add("    $c") }
$t.Add('')
$t.Add('2. Latencia de ingesta por fuente (del timestamp del dato al 204 de InfluxDB)')
foreach ($r in $latResumen) {
    $t.Add("  $($r.fuente): períodos de la persistencia dentro de la medición $($r.ventanas) (observados $($r.observadas), solo excluidas $($r.solo_excluidas), sin muestra de la fuente $($r.sin_muestra_de_la_fuente)); muestras de métricas ausentes $($r.muestras_ausentes)")
    $t.Add("    cobertura sobre la ventana nominal de $($r.ventana_nominal_s) s: tomas de la persistencia $($r.tomas_persistencia_s) s ($($r.tomas_persistencia_pct) %); latencia de $($r.fuente) $($r.cobertura_fuente_s) s ($($r.cobertura_fuente_pct) %)")
    if ($r.media_ponderada_ms -eq '') { $t.Add("    $($r.nota)"); continue }
    $t.Add("    media ponderada por eventos válidos: $($r.media_ponderada_ms) ms ($($r.eventos_validos) eventos válidos, $($r.excluidas) observaciones excluidas)")
    $t.Add("    máximo observado: $($r.maximo_ms) ms (ventana $($r.maximo_en))")
    $t.Add("    p95 por ventana de 10 s (síntesis de las ventanas, no un p95 de la corrida): mínimo $($r.p95_por_ventana_min_ms) ms, mediana $($r.p95_por_ventana_mediana_ms) ms, máximo $($r.p95_por_ventana_max_ms) ms; mediana de los p50 por ventana $($r.p50_por_ventana_mediana_ms) ms")
}
$t.Add('')
$t.Add('3. Recursos frente a la cuota efectiva (CPU en núcleos, memoria en MiB)')
$t.Add("  ventana nominal: $(Hora-De-Ns $inicio) a $(Hora-De-Ns $fin) (muestreo de docker stats y pico conjunto)")
$cgObs = @($recursos | Where-Object { $_.cgroup_desde -ne '' } | Select-Object -First 1)
if ($cgObs.Count -gt 0) { $t.Add("  intervalo del cgroup: lectura externa de inicio desde $($cgObs[0].cgroup_desde), lectura de fin hasta $($cgObs[0].cgroup_hasta); la CPU media del cgroup corresponde a ese intervalo, no a la ventana nominal") }
else { $t.Add('  intervalo del cgroup: sin observación') }
$t.Add("  muestreo (docker stats): $($horasTomas.Count) tomas dentro de la ventana, $cruzan que cruzan un borde (fuera del cálculo), $($ausentesRec.Count) fallidas$(if ($separaciones.Count -gt 0) { ", separación media $(Redondear (($separaciones | Measure-Object -Average).Average) 1) s y máxima $(Redondear (($separaciones | Measure-Object -Maximum).Maximum) 1) s" })")
foreach ($r in $recursos) {
    $t.Add("  $($r.servicio) ($($r.grupo)): cuota $($r.cuota_cpu_nucleos) núcleos y $($r.limite_memoria_mib) MiB")
    if ($r.tomas -gt 0) { $t.Add("    muestreo dentro de la ventana nominal, $($r.tomas) tomas: CPU media $($r.cpu_media_muestreada_nucleos) y máxima $($r.cpu_max_muestreada_nucleos); memoria media $($r.memoria_media_muestreada_mib) y máxima $($r.memoria_max_muestreada_mib)$(if ($r.memoria_max_muestreada_pct_limite) { " ($($r.memoria_max_muestreada_pct_limite) % del límite)" })") }
    if ($r.cgroup_cpu_media_nucleos -ne '') {
        $t.Add("    cgroup, entre sus dos lecturas ($($r.cgroup_desde) a $($r.cgroup_hasta), $($r.cgroup_intervalo_s) s de /proc/uptime): CPU media $($r.cgroup_cpu_media_nucleos)$(if ($r.cgroup_cpu_media_pct_cuota) { " ($($r.cgroup_cpu_media_pct_cuota) % de la cuota)" }); períodos frenados por la cuota $($r.periodos_frenados_pct) %, $($r.tiempo_frenado_s) s frenado")
        $t.Add("    cgroup, memoria (uso total con caché y memoria del kernel): máximo histórico $($r.memoria_max_historica_inicio_mib) MiB en la lectura de inicio y $($r.memoria_max_historica_fin_mib) MiB en la de fin; $($r.memoria_max_entre_lecturas_cgroup); encuentros con el límite (failcnt) +$($r.encuentros_con_el_limite); terminaciones por OOM (oom_kill) +$($r.oom_kill)")
    }
    if ($r.nota) { $t.Add("    $($r.nota.TrimEnd(' ', ';'))") }
}
$cpuSeis = @($recursos | Where-Object { $_.grupo -eq 'middleware' -and $_.cgroup_cpu_media_nucleos -ne '' })
if ($cpuSeis.Count -eq $Middleware.Count) {
    $suma = ($cpuSeis | ForEach-Object { Real $_.cgroup_cpu_media_nucleos } | Measure-Object -Sum).Sum
    $t.Add("  middleware (seis contenedores), CPU media del cgroup entre sus dos lecturas: $(Redondear $suma 4) núcleos de $(Redondear $PresupuestoCpu 1) ($(Redondear (100 * $suma / $PresupuestoCpu) 1) %)")
} else { $t.Add("  middleware (seis contenedores), CPU media del cgroup entre sus dos lecturas: sin observación ($($cpuSeis.Count) de $($Middleware.Count) contenedores)") }
if ($completas.Count -gt 0) {
    $pico = $completas | Sort-Object memoria -Descending | Select-Object -First 1
    $picoCpu = $completas | Sort-Object cpu -Descending | Select-Object -First 1
    $t.Add("  middleware, pico conjunto muestreado en la ventana nominal ($($completas.Count) tomas enteras dentro de la ventana con datos válidos de los seis, $incompletas incompletas): memoria $(MiB $pico.memoria) de $(MiB $PresupuestoMemoria) MiB ($(Redondear (100 * $pico.memoria / $PresupuestoMemoria) 1) %) a las $($pico.hora); CPU máxima $(Redondear $picoCpu.cpu 4) de $(Redondear $PresupuestoCpu 1) núcleos a las $($picoCpu.hora), media $(Redondear (($completas | ForEach-Object { $_.cpu } | Measure-Object -Average).Average) 4)")
} else { $t.Add('  middleware, pico conjunto muestreado: sin observación (ninguna toma completa)') }
$t.Add('')
$t.Add("4. Observaciones ausentes: $($ausencias.Count) (detalle en regimen-ausencias.csv)")
foreach ($a in $ausencias) { $t.Add("  $($a.que), $($a.serie): $($a.desde) a $($a.hasta), $($a.cantidad); $($a.detalle)") }
$t | Set-Content -LiteralPath $salidas['regimen.txt'] -Encoding UTF8
$t
