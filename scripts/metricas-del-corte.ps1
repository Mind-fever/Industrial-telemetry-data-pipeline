# Métricas durante un corte de InfluxDB (A12; punto 4 de Román al aprobar A4).
# Contesta tres preguntas, cada una con su evidencia:
#
# 1. ¿Cada muestra publicada en el bus quedó en InfluxDB con su timestamp
#    original y sus mismos valores? Compara metricas-bus.txt
#    (capturar-metricas.ps1) con las mediciones de métricas de InfluxDB. Una
#    muestra se identifica por medición, etiquetas y timestamp, como un punto
#    de InfluxDB 1.x. Se informa lo que está solo en el bus, lo que está solo
#    en InfluxDB y los campos distintos. Lo que está solo en InfluxDB se busca
#    entre la hora en que la captura quedó lista más 1 s y su fin menos 5 s:
#    fuera de eso, una muestra pudo publicarse sin suscripción.
#    Antes de comparar se observa el cierre de METRICAS: la última secuencia
#    del stream (leída al empezar este script, después de terminada la
#    captura) y el piso de confirmación de persistencia-metricas hasta
#    alcanzarla. Si no la alcanza, lo que está solo en el bus queda
#    "pendiente", no "ausente en InfluxDB", y el resultado queda INCONCLUSO.
#
# 2. ¿Faltan muestras? Cada componente publica sus contadores cada 10 s (más
#    una al arrancar y otra en un cierre ordenado, que en un ensayo no hay).
#    Las muestras esperadas salen de la ventana (la de "solo en InfluxDB"),
#    para cada serie esperada: los dos adaptadores, el núcleo y la persistencia
#    por stream, estén o no en InfluxDB. Dentro del mismo arranque, dos
#    muestras seguidas separadas por más de 15 s marcan un hueco, y se cuentan
#    redondeo(separación / 10 s) - 1 muestras ausentes, en los instantes
#    anterior + 10 s, + 20 s... Los bordes de la ventana cuentan como una
#    muestra: una serie que deja de publicar a mitad del ensayo tiene
#    ausentes hasta el final, y una sin muestras tiene redondeo(ventana /
#    10 s) ausentes. Al corte se le atribuyen solo los instantes esperados
#    que caen entre la orden del corte y la de restablecimiento. Las demás
#    mediciones (latencia, nats, jetstream_*) no tienen una muestra
#    garantizada cada 10 s: solo entran en la comparación de la pregunta 1.
#
# 3. ¿Se llenó METRICAS? Con /jsz (streams.csv de observar-streams.ps1): la
#    ocupación inicial y la máxima de los dos streams frente a su capacidad
#    (tienen que estar los dos: si falta uno, el resultado no es observado), y
#    el incremento de metricas_no_publicadas de cada componente entre
#    contadores-inicio.csv y contadores-fin.csv.
#
# Las respuestas de InfluxDB quedan comprimidas en influx-metricas/.
#
# Archivos: metricas-comparacion.csv (las diferencias, si hay),
# metricas-series.csv (muestras, huecos y ausentes por serie, en toda la
# captura y durante el corte), metricas-huecos.csv (si hay),
# metricas-streams.csv y metricas-corte.txt (el resumen).
#
#   .\scripts\metricas-del-corte.ps1 -Carpeta $c -Proyecto ensayo-a12
param(
    [Parameter(Mandatory)] [string]$Carpeta,
    [Parameter(Mandatory)] [string]$Proyecto,
    [int]$MinutosPorConsulta = 10,
    # Plazo para que persistencia-metricas confirme hasta la última secuencia
    # de METRICAS.
    [int]$EsperaCierreSegundos = 60
)
. $PSScriptRoot\comun.ps1
Comprobar-Carpeta $Carpeta
Comprobar-Puertos $Proyecto
$salidas = @{}
foreach ($n in 'metricas-comparacion.csv', 'metricas-series.csv', 'metricas-huecos.csv', 'metricas-streams.csv', 'metricas-corte.txt', 'influx-metricas.csv') {
    $salidas[$n] = Archivo $Carpeta $n
}
$carpetaRespuestas = Join-Path $Carpeta 'influx-metricas'
if (Test-Path -LiteralPath $carpetaRespuestas) { throw "La carpeta $carpetaRespuestas ya existe y no se sobrescribe" }
$inconcluso = New-Object 'System.Collections.Generic.List[string]'

function Valor-Linea([string]$Ruta, [string]$Clave) {
    $l = @(Get-Content -LiteralPath $Ruta -Encoding UTF8 | Where-Object { $_.StartsWith("${Clave}: ") })
    if ($l.Count -ne 1) { throw "$(Split-Path -Leaf $Ruta) no tiene una línea '${Clave}:'" }
    $l[0].Substring($Clave.Length + 2) -replace ' \(.*\)\z', ''
}
# Clave de un punto: medición, etiquetas no vacías en orden y timestamp.
function Clave-Punto([string]$Medicion, $Etiquetas, [int64]$Ts) {
    $t = @()
    if ($Etiquetas) {
        foreach ($p in @($Etiquetas.PSObject.Properties | Sort-Object Name)) { if ("$($p.Value)") { $t += "$($p.Name)=$($p.Value)" } }
    }
    "$Medicion|$($t -join ',')|$Ts"
}

# Instantes del corte.
$corteNs = [int64](Fila-Unica (Join-Path $Carpeta 'corte.csv') 'paso' 'Orden del corte').instante_ns
$restOrden = (Fila-Unica (Join-Path $Carpeta 'hitos.csv') 'hito' 'Orden de restablecimiento').instante
$restNs = Ns-De-Hora $restOrden

# 1. Lo publicado en el bus.
$info = Join-Path $Carpeta 'metricas-bus-info.txt'
if (-not (Test-Path -LiteralPath $info)) { throw 'Falta metricas-bus-info.txt (capturar-metricas.ps1)' }
$completa = Valor-Linea $info 'completa'
if ($completa -cne 'si') { $inconcluso.Add("la captura del bus no está completa ($completa)") }
$listaNs = Ns-De-Hora (Valor-Linea $info 'lista')
$finNs = Ns-De-Hora (Valor-Linea $info 'fin')
$bus = Nuevo-Diccionario
$repetidasBus = 0
foreach ($l in [IO.File]::ReadAllLines((Join-Path $Carpeta 'metricas-bus.txt'), [Text.Encoding]::UTF8)) {
    $m = $l | ConvertFrom-Json
    $campos = Nuevo-Diccionario
    if ($m.enteros) { foreach ($p in $m.enteros.PSObject.Properties) { $campos[$p.Name] = [pscustomobject]@{ tipo = 'entero'; valor = [int64]$p.Value } } }
    if ($m.reales) { foreach ($p in $m.reales.PSObject.Properties) { $campos[$p.Name] = [pscustomobject]@{ tipo = 'real'; valor = [double]$p.Value } } }
    $k = Clave-Punto $m.medicion $m.etiquetas ([int64]$m.timestamp)
    if ($bus.ContainsKey($k)) { $repetidasBus += 1; continue }
    $bus[$k] = [pscustomobject]@{ medicion = $m.medicion; ts = [int64]$m.timestamp; campos = $campos }
}
if ($bus.Count -eq 0) { throw 'metricas-bus.txt no tiene muestras' }
$tsBus = @($bus.Values | ForEach-Object { $_.ts } | Sort-Object)

# Cierre de METRICAS: lo que se publicó tiene que estar confirmado por
# persistencia-metricas antes de buscarlo en InfluxDB.
$objetivoMetricas = $null; $pisoMetricas = $null
$limite = (Get-Date).AddSeconds($EsperaCierreSegundos)
do {
    try {
        $s = @(Leer-Jsz | Where-Object { $_.name -ceq 'METRICAS' })
        if ($s.Count -eq 1 -and $null -ne $s[0].state -and $null -ne $s[0].state.last_seq) {
            if ($null -eq $objetivoMetricas) { $objetivoMetricas = [int64]$s[0].state.last_seq }
            $c = @($s[0].consumer_detail | Where-Object { $_.name -ceq 'persistencia-metricas' })
            if ($c.Count -eq 1 -and $null -ne $c[0].ack_floor -and $null -ne $c[0].ack_floor.stream_seq) { $pisoMetricas = [int64]$c[0].ack_floor.stream_seq }
        }
    } catch { }
    if ($null -ne $objetivoMetricas -and $null -ne $pisoMetricas -and $pisoMetricas -ge $objetivoMetricas) { break }
    Start-Sleep -Milliseconds 500
} while ((Get-Date) -lt $limite)
$cierreMetricas = ($null -ne $objetivoMetricas -and $null -ne $pisoMetricas -and $pisoMetricas -ge $objetivoMetricas)
if ($cierreMetricas) { $lineaCierre = "cierre de METRICAS: alcanzado (piso de persistencia-metricas $pisoMetricas, última secuencia $objetivoMetricas)" }
elseif ($null -eq $objetivoMetricas) { $lineaCierre = 'cierre de METRICAS: sin observación (falta el stream METRICAS o state.last_seq)' }
elseif ($null -eq $pisoMetricas) { $lineaCierre = "cierre de METRICAS: sin observación (falta el consumidor persistencia-metricas o ack_floor.stream_seq; última secuencia $objetivoMetricas)" }
else { $lineaCierre = "cierre de METRICAS: no alcanzado en $EsperaCierreSegundos s (piso $pisoMetricas, última secuencia $objetivoMetricas)" }

# Lo que quedó en InfluxDB, desde la primera muestra capturada hasta el fin de
# la captura, en tramos para que ninguna respuesta sea enorme.
New-Item -ItemType Directory -Path $carpetaRespuestas | Out-Null
$influx = Nuevo-Diccionario
$desde = [Math]::Min($tsBus[0], $listaNs)
$hasta = [Math]::Max($tsBus[-1], $finNs) + 1
$paso = [int64]$MinutosPorConsulta * 60 * 1000000000
$n = 0
for ($a = $desde; $a -lt $hasta; $a += $paso) {
    $b = [Math]::Min($a + $paso, $hasta)
    $n += 1
    $archivo = 'consulta-{0:D3}.json.gz' -f $n
    $q = "SELECT * FROM contadores, latencia, nats, jetstream_stream, jetstream_consumidor WHERE time >= $a AND time < $b GROUP BY *"
    $r = Consultar-Influx-Guardando $q (Join-Path $carpetaRespuestas $archivo)
    $puntos = 0
    foreach ($s in $r.series) {
        foreach ($fila in $s.values) {
            $puntos += 1
            $campos = Nuevo-Diccionario
            for ($i = 1; $i -lt $s.columns.Count; $i++) {
                if ($null -ne $fila[$i]) { $campos[$s.columns[$i]] = $fila[$i] }
            }
            $influx[(Clave-Punto $s.name $s.tags ([int64]$fila[0]))] = [pscustomobject]@{ medicion = $s.name; tags = $s.tags; ts = [int64]$fila[0]; campos = $campos }
        }
    }
    [pscustomobject]@{ archivo = "influx-metricas/$archivo"; consulta = $q; bytes_sin_comprimir = $r.bytes; puntos = $puntos } |
        Export-Csv -LiteralPath $salidas['influx-metricas.csv'] -Append -NoTypeInformation -Encoding UTF8
}

$diferencias = New-Object 'System.Collections.Generic.List[object]'
$coinciden = 0
foreach ($k in $bus.Keys) {
    $e = $bus[$k]
    if (-not $influx.ContainsKey($k)) {
        if ($cierreMetricas) { $diferencias.Add([pscustomobject]@{ clave = $k; hora = Hora-De-Ns $e.ts; diferencia = 'solo en el bus'; detalle = '' }) }
        else { $diferencias.Add([pscustomobject]@{ clave = $k; hora = Hora-De-Ns $e.ts; diferencia = 'pendiente'; detalle = 'METRICAS sin confirmar hasta su última secuencia: no se sabe si falta en InfluxDB' }) }
        continue
    }
    $p = $influx[$k]
    $mal = @()
    foreach ($c in $e.campos.Keys) {
        if (-not $p.campos.ContainsKey($c)) { $mal += "falta $c"; continue }
        $esperado = $e.campos[$c]
        if ($esperado.tipo -eq 'entero') {
            if ([int64]$p.campos[$c] -ne $esperado.valor) { $mal += "$c bus $($esperado.valor) InfluxDB $($p.campos[$c])" }
        }
        elseif ([Math]::Abs([double]$p.campos[$c] - $esperado.valor) -gt 1e-12 * [Math]::Max(1.0, [Math]::Abs($esperado.valor))) {
            $mal += "$c bus $(Texto-Real $esperado.valor) InfluxDB $(Texto-Real ([double]$p.campos[$c]))"
        }
    }
    foreach ($c in $p.campos.Keys) { if (-not $e.campos.ContainsKey($c)) { $mal += "$c solo en InfluxDB" } }
    if ($mal.Count -gt 0) { $diferencias.Add([pscustomobject]@{ clave = $k; hora = Hora-De-Ns $e.ts; diferencia = 'campos distintos'; detalle = $mal -join '; ' }) }
    else { $coinciden += 1 }
}
$desdeSolo = $listaNs + 1000000000
$hastaSolo = $finNs - 5000000000
foreach ($k in $influx.Keys) {
    $p = $influx[$k]
    if ($p.ts -ge $desdeSolo -and $p.ts -le $hastaSolo -and -not $bus.ContainsKey($k)) {
        $diferencias.Add([pscustomobject]@{ clave = $k; hora = Hora-De-Ns $p.ts; diferencia = 'solo en InfluxDB'; detalle = '' })
    }
}
if ($diferencias.Count -gt 0) { $diferencias | Sort-Object clave | Export-Csv -LiteralPath $salidas['metricas-comparacion.csv'] -NoTypeInformation -Encoding UTF8 }

# 2. Muestras ausentes en las series de contadores, en la ventana.
$esperadas = @('adaptador-modbus-01|', 'adaptador-mqtt-01|', 'nucleo|', 'persistencia|metricas', 'persistencia|telemetria')
$porSerie = Nuevo-Diccionario
foreach ($k in $esperadas) { $porSerie[$k] = [System.Collections.Generic.List[object]]::new() }
foreach ($p in $influx.Values) {
    if ($p.medicion -cne 'contadores' -or $p.ts -lt $desdeSolo -or $p.ts -gt $hastaSolo) { continue }
    $k = "$($p.tags.componente)|$($p.tags.stream)"
    if (-not $porSerie.ContainsKey($k)) { $porSerie[$k] = [System.Collections.Generic.List[object]]::new() }
    $porSerie[$k].Add($p)
}
$diez = [int64]10000000000
$filasSeries = New-Object 'System.Collections.Generic.List[object]'
$huecos = New-Object 'System.Collections.Generic.List[object]'
# Ausentes en un tramo de A a B: redondeo((B - A) / 10 s) - 1 si la separación
# pasa de 15 s, en los instantes A + 10 s, A + 20 s... Devuelve cuántos y
# cuántos caen en el corte.
function Ausentes-Entre([int64]$A, [int64]$B) {
    $sep = $B - $A
    if ($sep -le 15000000000) { return @(0, 0) }
    $faltan = [int][Math]::Round($sep / 1e10) - 1
    $enCorte = 0
    for ($k = 1; $k -le $faltan; $k++) { $t = $A + $k * $diez; if ($t -ge $corteNs -and $t -lt $restNs) { $enCorte += 1 } }
    @($faltan, $enCorte)
}
foreach ($serie in $porSerie.Keys) {
    $m = @($porSerie[$serie] | Sort-Object ts)
    $ausentes = 0; $ausentesCorte = 0; $reinicios = 0; $nHuecos = 0
    # Bordes de la ventana como si fueran muestras: lo que falta al principio
    # y al final también es ausente.
    $tramos = @()
    if ($m.Count -eq 0) { $tramos += , @($desdeSolo, $hastaSolo, 'ventana sin muestras') }
    else {
        $tramos += , @($desdeSolo, $m[0].ts, 'principio de la ventana')
        for ($i = 1; $i -lt $m.Count; $i++) {
            if ("$($m[$i].campos['arranque'])" -cne "$($m[$i - 1].campos['arranque'])") { $reinicios += 1; continue }
            $tramos += , @($m[$i - 1].ts, $m[$i].ts, 'entre muestras')
        }
        $tramos += , @($m[-1].ts, $hastaSolo, 'final de la ventana')
    }
    foreach ($t in $tramos) {
        $r = Ausentes-Entre $t[0] $t[1]
        if ($t[2] -ceq 'ventana sin muestras') { $r = @([int][Math]::Round(($t[1] - $t[0]) / 1e10), 0); for ($k = 0; $k -lt $r[0]; $k++) { $x = $t[0] + $k * $diez; if ($x -ge $corteNs -and $x -lt $restNs) { $r[1] += 1 } } }
        if ($r[0] -eq 0) { continue }
        $ausentes += $r[0]; $ausentesCorte += $r[1]; $nHuecos += 1
        $huecos.Add([pscustomobject]@{ serie = $serie; tramo = $t[2]; desde = Hora-De-Ns $t[0]; hasta = Hora-De-Ns $t[1]; separacion_s = Texto-Real (($t[1] - $t[0]) / 1e9); ausentes = $r[0]; ausentes_durante_el_corte = $r[1] })
    }
    $enCorte = 0
    foreach ($x in $m) { if ($x.ts -ge $corteNs -and $x.ts -lt $restNs) { $enCorte += 1 } }
    $filasSeries.Add([pscustomobject]@{
        serie = $serie; esperada = $(if ($esperadas -contains $serie) { 'si' } else { 'no' }); muestras = $m.Count
        primera = $(if ($m.Count) { Hora-De-Ns $m[0].ts } else { '' }); ultima = $(if ($m.Count) { Hora-De-Ns $m[-1].ts } else { '' })
        huecos = $nHuecos; ausentes = $ausentes; reinicios = $reinicios
        muestras_durante_el_corte = $enCorte; ausentes_durante_el_corte = $ausentesCorte
    })
}
$filasSeries | Sort-Object serie | Export-Csv -LiteralPath $salidas['metricas-series.csv'] -NoTypeInformation -Encoding UTF8
if ($huecos.Count -gt 0) { $huecos | Export-Csv -LiteralPath $salidas['metricas-huecos.csv'] -NoTypeInformation -Encoding UTF8 }

# 3. Ocupación de los streams y muestras no publicadas.
$rutaStreams = Join-Path $Carpeta 'streams.csv'
$filasStreams = New-Object 'System.Collections.Generic.List[object]'
if (-not (Test-Path -LiteralPath $rutaStreams)) { $inconcluso.Add('sin observación de los streams (falta streams.csv)') }
else {
    foreach ($g in @(Import-Csv -LiteralPath $rutaStreams -Encoding UTF8 | Group-Object stream)) {
        $f = @($g.Group)
        $max = ($f | ForEach-Object { [int64]$_.bytes } | Measure-Object -Maximum).Maximum
        $cap = [int64]$f[0].max_bytes
        $filaMax = $f | Where-Object { [int64]$_.bytes -eq $max } | Select-Object -First 1
        $filasStreams.Add([pscustomobject]@{
            stream = $g.Name; observaciones = $f.Count; primera = $f[0].hora; ultima = $f[-1].hora
            bytes_iniciales = $f[0].bytes; mensajes_iniciales = $f[0].mensajes
            bytes_maximos = $max; hora_del_maximo = $filaMax.hora; capacidad = $cap
            maximo_sobre_capacidad_pct = Texto-Real ([Math]::Round(100.0 * $max / $cap, 3))
        })
    }
    $filasStreams | Export-Csv -LiteralPath $salidas['metricas-streams.csv'] -NoTypeInformation -Encoding UTF8
    foreach ($nombre in 'TELEMETRIA', 'METRICAS') {
        if (@($filasStreams | Where-Object { $_.stream -ceq $nombre }).Count -eq 0) { $inconcluso.Add("sin observación de $nombre en streams.csv") }
    }
}
$ci = Leer-Contadores (Join-Path $Carpeta 'contadores-inicio.csv')
$cf = Leer-Contadores (Join-Path $Carpeta 'contadores-fin.csv')
$noPublicadas = @()
foreach ($clave in @('adaptador-modbus-01|', 'adaptador-mqtt-01|', 'nucleo|', 'persistencia|telemetria')) {
    $d = Incremento $ci $cf $clave 'metricas_no_publicadas'
    if ($d.observado) { $noPublicadas += "$($clave.TrimEnd('|')) $($d.valor)" } else { $noPublicadas += "$($clave.TrimEnd('|')) $($d.nota)"; $inconcluso.Add("metricas_no_publicadas de $($clave.TrimEnd('|')): $($d.nota)") }
}

$nPendientes = @($diferencias | Where-Object { $_.diferencia -ceq 'pendiente' }).Count
if ($nPendientes -gt 0) { $inconcluso.Add("$nPendientes muestras del bus pendientes: METRICAS sin confirmar hasta su última secuencia") }
$texto = New-Object 'System.Collections.Generic.List[string]'
$estado = 'observado'
if ($inconcluso.Count -gt 0) { $estado = 'INCONCLUSO: ' + ($inconcluso -join '; ') }
$texto.Add("estado: $estado")
$texto.Add("calculado: $(Hora)")
$texto.Add("captura del bus: lista $(Hora-De-Ns $listaNs), fin $(Hora-De-Ns $finNs), completa: $completa")
$texto.Add("corte: orden $(Hora-De-Ns $corteNs); orden de restablecimiento $restOrden")
$texto.Add($lineaCierre)
$texto.Add("1. muestras en el bus: $($bus.Count) (repetidas en el bus: $repetidasBus); en InfluxDB con el mismo timestamp y los mismos valores: $coinciden")
$texto.Add("   solo en el bus: $(@($diferencias | Where-Object { $_.diferencia -ceq 'solo en el bus' }).Count); pendientes: $nPendientes; campos distintos: $(@($diferencias | Where-Object { $_.diferencia -ceq 'campos distintos' }).Count); solo en InfluxDB (entre $(Hora-De-Ns $desdeSolo) y $(Hora-De-Ns $hastaSolo)): $(@($diferencias | Where-Object { $_.diferencia -ceq 'solo en InfluxDB' }).Count)")
$texto.Add("2. series de contadores entre $(Hora-De-Ns $desdeSolo) y $(Hora-De-Ns $hastaSolo) (una muestra cada 10 s; hueco: más de 15 s entre dos muestras del mismo arranque o con un borde de la ventana):")
foreach ($f in ($filasSeries | Sort-Object serie)) {
    if ($f.muestras -eq 0) { $texto.Add("   $($f.serie): sin muestras en la ventana, $($f.ausentes) ausentes; durante el corte $($f.ausentes_durante_el_corte) ausentes"); continue }
    $texto.Add("   $($f.serie): $($f.muestras) muestras de $($f.primera) a $($f.ultima), $($f.huecos) huecos, $($f.ausentes) ausentes, $($f.reinicios) reinicios; durante el corte $($f.muestras_durante_el_corte) muestras y $($f.ausentes_durante_el_corte) ausentes")
}
$texto.Add('3. streams (observación de /jsz):')
foreach ($f in $filasStreams) {
    $texto.Add("   $($f.stream): inicial $($f.bytes_iniciales) B ($($f.mensajes_iniciales) mensajes), máximo $($f.bytes_maximos) B a las $($f.hora_del_maximo), capacidad $($f.capacidad) B ($($f.maximo_sobre_capacidad_pct) %)")
}
$texto.Add("   incremento de metricas_no_publicadas: $($noPublicadas -join '; ')")
$texto | Set-Content -LiteralPath $salidas['metricas-corte.txt'] -Encoding UTF8
$texto
