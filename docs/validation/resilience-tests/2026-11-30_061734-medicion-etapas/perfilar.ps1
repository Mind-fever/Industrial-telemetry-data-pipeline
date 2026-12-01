# Medición por etapa de la prueba de escala de A12 (240.000 lecturas), con el
# código anterior a la corrección (-Version antes) o el corregido (despues).
# Herramienta de trabajo, fuera del repositorio: replica las etapas de
# Lecturas-De-Pcap, porcentaje-persistido y analizar-corte sobre los datos de
# la prueba de escala, con Measure-Command en cada una. Las funciones "antes"
# se toman del texto de HEAD (comun.ps1) y de la copia de analizar-corte.ps1
# guardada antes de cambiarla; las "despues", del comun.ps1 actual.
param(
    [Parameter(Mandatory)] [ValidateSet('antes', 'despues')] [string]$Version,
    [Parameter(Mandatory)] [string]$Escala,      # carpeta escala de la prueba
    [Parameter(Mandatory)] [string]$Trabajo,     # carpeta vacía para salidas
    [Parameter(Mandatory)] [string]$Repo
)
. (Join-Path $Repo 'scripts\comun.ps1')
$antesDir = Join-Path $PSScriptRoot 'antes'
if ($Version -eq 'antes') {
    $texto = [IO.File]::ReadAllText((Join-Path $antesDir 'comun-HEAD.ps1'), [Text.Encoding]::UTF8)
    foreach ($nombre in 'Bytes-De-Hex', 'Consultar-Puntos', 'Comparar-Identidades') {
        $m = [regex]::Match($texto, "(?ms)^function $nombre\b.*?^\}\r?$")
        if (-not $m.Success) { throw "No encontré $nombre en HEAD" }
        . ([scriptblock]::Create($m.Value.Replace("function $nombre", "function global:$nombre")))
    }
}
$tiempos = New-Object 'System.Collections.Generic.List[object]'
function Etapa([string]$Nombre, [scriptblock]$Cuerpo) {
    $s = [Diagnostics.Stopwatch]::StartNew()
    $detalle = & $Cuerpo
    $s.Stop()
    $tiempos.Add([pscustomobject]@{ version = $Version; etapa = $Nombre; segundos = [Math]::Round($s.Elapsed.TotalSeconds, 1); detalle = "$detalle" })
    "{0,-55} {1,8:N1} s  {2}" -f $Nombre, $s.Elapsed.TotalSeconds, $detalle | Write-Host
}
$mapeo = Leer-Mapeo (Join-Path $Repo 'config\mapeos')

# --- Decodificación del pcap (Lecturas-De-Pcap partida en dos) ---
$pcap = Join-Path $Escala 'captura-nucleo.pcap.gz'
$campos = @('frame.number', 'frame.time_epoch', 'tcp.stream', 'tcp.len', 'tcp.analysis.lost_segment', 'tcp.reassembled_in',
    'http.request', 'http.request.method', 'http.request.uri', 'http.file_data')
Etapa 'Decodificación: solo tshark y sus filas (Correr-Tshark)' { $t = Correr-Tshark $pcap @('-d', 'tcp.port==8080,http') $campos; "$($t.filas.Count) filas, $($t.tshark)" }
Etapa 'Decodificación completa (Lecturas-De-Pcap: tshark y PowerShell)' { $d = Lecturas-De-Pcap $pcap 8080; "$($d.lecturas.Count) lecturas, $($d.problemas.Count) problemas" }


# --- porcentaje-persistido ---
$esperado = Nuevo-Esperado
Etapa 'Porcentaje: conjunto esperado desde lecturas-nucleo.csv' {
    foreach ($l in (Import-Csv -LiteralPath (Join-Path $Escala 'lecturas-nucleo.csv') -Encoding UTF8)) {
        $valor = Leer-Numero $l.valor 'valor'
        $ts = [int64]::Parse($l.timestamp, $Invariante)
        Agregar-Lectura $esperado $mapeo $l.fuente $l.origen $valor $ts 'entrada del núcleo'
    }
    "$($esperado.identidades.Count) identidades"
}
# 36.000 mensajes MQTT (1 h, diez compresores), con la forma del simulador.
$rutaBroker = Join-Path $Trabajo 'mqtt-broker-sintetico.txt'
$base = [DateTimeOffset]::Parse('2026-11-27T13:00:00.000-03:00')
$lineas = New-Object 'System.Collections.Generic.List[string]'
for ($s = 0; $s -lt 3600; $s++) {
    $t = $base.AddSeconds($s)
    for ($c = 1; $c -le 10; $c++) {
        $lineas.Add(('{0}.000000000 planta/linea1/compresor-{1} {{"ts":"{2}","presion_bar":{3},"temperatura_c":{4},"en_marcha":{5}}}' -f $t.ToUnixTimeSeconds(), $c, $t.ToString('yyyy-MM-ddTHH:mm:ss.fffzzz'), (0.8 + $c / 10).ToString($Invariante), (37.13 + $c).ToString($Invariante), $(if ($s % 2) { 'true' } else { 'false' })))
    }
}
[IO.File]::WriteAllLines($rutaBroker, $lineas)
$esperadoMqtt = Nuevo-Esperado
Etapa 'Porcentaje: 36.000 mensajes del broker (Lecturas-De-Payload)' {
    $n = 0
    foreach ($linea in [IO.File]::ReadAllLines($rutaBroker, [Text.Encoding]::UTF8)) {
        $m = [regex]::Match($linea, '\A\d+\.\d{9} (?<topic>\S+) (?<payload>.*)\z')
        $p = Lecturas-De-Payload $m.Groups['topic'].Value $m.Groups['payload'].Value 'ts'
        foreach ($l in $p.lecturas) { $n += 1; Agregar-Lectura $esperadoMqtt $mapeo 'mqtt-01' $l.origen $l.valor $l.timestamp 'broker' }
    }
    "$n lecturas, $($esperadoMqtt.identidades.Count) identidades"
}
Etapa 'Porcentaje: Consultar-Puntos' { $script:puntos = Consultar-Puntos $esperado; "$($puntos.Count) claves" }
Etapa 'Porcentaje: Comparar-Identidades' { $script:resultado = @(Comparar-Identidades $esperado $puntos 1e-9 $null); "$($resultado.Count) filas" }
Etapa 'Porcentaje: esperadas.csv' {
    $ruta = Join-Path $Trabajo "esperadas-$Version.csv"
    if ($Version -eq 'antes') {
        @($esperado.identidades.Values | ForEach-Object {
            [pscustomobject]@{ fuente = $_.fuente; activo = $_.activo; variable = $_.variable; unidad = $_.unidad
                timestamp = [string]$_.timestamp; valor_esperado = Texto-Real $_.valor_esperado
                origen = $_.origen; valor_lectura = Texto-Real $_.valor_lectura; procedencia = $_.procedencia }
        }) | Export-Csv -LiteralPath $ruta -NoTypeInformation -Encoding UTF8
    } else {
        $filasE = New-Object 'System.Collections.Generic.List[object]'
        foreach ($e in $esperado.identidades.Values) {
            $filasE.Add([pscustomobject]@{ fuente = $e.fuente; activo = $e.activo; variable = $e.variable; unidad = $e.unidad
                timestamp = [string]$e.timestamp; valor_esperado = Texto-Real $e.valor_esperado
                origen = $e.origen; valor_lectura = Texto-Real $e.valor_lectura; procedencia = $e.procedencia })
        }
        $filasE | Export-Csv -LiteralPath $ruta -NoTypeInformation -Encoding UTF8
    }
}
Etapa 'Porcentaje: persistido.csv' { $resultado | Export-Csv -LiteralPath (Join-Path $Trabajo "persistido-$Version.csv") -NoTypeInformation -Encoding UTF8 }
Etapa 'Porcentaje: faltantes, cuentas y resumen' {
    if ($Version -eq 'antes') {
        $faltantes = @($resultado | Where-Object { $_.estado -cne 'correcta' })
        $nC = @($resultado | Where-Object { $_.estado -ceq 'conflicto' }).Count
        $nA = @($resultado | Where-Object { $_.estado -ceq 'anterior al inicio' }).Count
        function LR([string]$Nombre, $Filas) {
            $total = @($Filas).Count
            $correctas = @($Filas | Where-Object { $_.estado -ceq 'correcta' }).Count
            $estados = (@('falta', 'unidad distinta', 'valor distinto', 'conflicto', 'anterior al inicio') | ForEach-Object { $e = $_; "${e}: $(@($Filas | Where-Object { $_.estado -ceq $e }).Count)" }) -join ', '
            "${Nombre}: $correctas de $total ($estados)"
        }
        $out = @()
        foreach ($f in @($resultado | ForEach-Object { $_.fuente } | Sort-Object -Unique)) {
            $filasF = @($resultado | Where-Object { $_.fuente -ceq $f })
            $ts = @($filasF | ForEach-Object { [int64]$_.timestamp } | Sort-Object)
            $out += (LR $f $filasF) + " $($ts[0]) $($ts[-1])"
        }
        $out += LR 'total' $resultado
    } else {
        $cuentas = Nuevo-Diccionario; $primero = Nuevo-Diccionario; $ultimo = Nuevo-Diccionario
        $faltantes = New-Object 'System.Collections.Generic.List[object]'
        foreach ($r in $resultado) {
            if ($r.estado -cne 'correcta') { $faltantes.Add($r) }
            foreach ($k in @("$($r.fuente)|$($r.estado)", "$($r.fuente)|", "*|$($r.estado)", '*|')) {
                if ($cuentas.ContainsKey($k)) { $cuentas[$k] += 1 } else { $cuentas[$k] = 1 }
            }
            $ts = [int64]$r.timestamp
            if (-not $primero.ContainsKey($r.fuente) -or $ts -lt $primero[$r.fuente]) { $primero[$r.fuente] = $ts }
            if (-not $ultimo.ContainsKey($r.fuente) -or $ts -gt $ultimo[$r.fuente]) { $ultimo[$r.fuente] = $ts }
        }
        $out = "$($cuentas['*|']) total"
    }
    ($out -join ' | ')
}

# --- analizar-corte ---
$esperadoA = Nuevo-Esperado
Etapa 'Analizar: esperadas.csv a identidades' {
    foreach ($e in (Import-Csv -LiteralPath (Join-Path $Escala 'esperadas.csv') -Encoding UTF8)) {
        $ts = [int64]::Parse($e.timestamp, $Invariante)
        $clave = "$($e.fuente)|$($e.activo)|$($e.variable)|$ts"
        $esperadoA.identidades[$clave] = [pscustomobject]@{ clave = $clave; fuente = $e.fuente; activo = $e.activo; variable = $e.variable; unidad = $e.unidad
            timestamp = $ts; valor_esperado = (Leer-Numero $e.valor_esperado 'esperadas.csv'); origen = $e.origen; valor_lectura = $e.valor_lectura; procedencia = $e.procedencia }
    }
    "$($esperadoA.identidades.Count) identidades"
}
$persistidoA = Nuevo-Diccionario
Etapa 'Analizar: persistido.csv a diccionario' {
    foreach ($p in (Import-Csv -LiteralPath (Join-Path $Escala 'persistido.csv') -Encoding UTF8)) { $persistidoA["$($p.fuente)|$($p.activo)|$($p.variable)|$($p.timestamp)"] = $p }
    "$($persistidoA.Count) filas"
}
$tss = @($esperadoA.identidades.Values | ForEach-Object { $_.timestamp } | Sort-Object)
$inicioNs = $tss[0] - 1000000000; $finNs = $tss[-1] + 1000000000
Etapa 'Analizar: identidades fuera de la ventana' {
    if ($Version -eq 'antes') { $n = @($esperadoA.identidades.Values | Where-Object { $_.timestamp -lt $inicioNs -or $_.timestamp -gt $finNs }).Count }
    else { $n = 0; foreach ($e in $esperadoA.identidades.Values) { if ($e.timestamp -lt $inicioNs -or $e.timestamp -gt $finNs) { $n += 1 } } }
    "$n"
}
$puntosA = Nuevo-Diccionario
Etapa 'Analizar: consulta completa (consultas, guardado y puntos)' {
    $dir = Join-Path $Trabajo "influx-$Version"; New-Item -ItemType Directory $dir | Out-Null
    $paso = [int64]5 * 60 * 1000000000; $n = 0; $total = 0
    for ($a = $inicioNs; $a -le $finNs; $a += $paso) {
        $b = [Math]::Min($a + $paso, $finNs + 1); $n += 1
        $r = Consultar-Influx-Guardando "SELECT valor FROM telemetria WHERE time >= $a AND time < $b GROUP BY fuente, activo, variable, unidad" (Join-Path $dir ('consulta-{0:D3}.json.gz' -f $n))
        foreach ($s in $r.series) {
            $t = $s.tags
            foreach ($fila in $s.values) {
                $total += 1
                $clave = "$($t.fuente)|$($t.activo)|$($t.variable)|$([int64]$fila[0])"
                if (-not $puntosA.ContainsKey($clave)) { $puntosA[$clave] = New-Object 'System.Collections.Generic.List[object]' }
                $puntosA[$clave].Add([pscustomobject]@{ unidad = $t.unidad; valor = [double]$fila[1] })
            }
        }
    }
    "$n consultas, $total puntos"
}
Etapa 'Analizar: Comparar-Identidades' { $script:recalculado = @(Comparar-Identidades $esperadoA $puntosA 1e-9); "$($recalculado.Count) filas" }
Etapa 'Analizar: comprobación cruzada con persistido.csv' {
    $d = 0
    foreach ($r in $recalculado) { $p = $persistidoA["$($r.fuente)|$($r.activo)|$($r.variable)|$($r.timestamp)"]; if (-not $p -or $p.estado -cne $r.estado) { $d += 1 } }
    "$d discrepancias"
}
Etapa 'Analizar: identidades con varios puntos y sobrantes' {
    if ($Version -eq 'antes') {
        $varios = @($puntosA.Keys | Where-Object { $puntosA[$_].Count -gt 1 } | ForEach-Object {
            [pscustomobject]@{ identidad = $_; puntos = $puntosA[$_].Count; unidades = (@($puntosA[$_] | ForEach-Object { $_.unidad }) -join ' ') } })
    } else {
        $varios = New-Object 'System.Collections.Generic.List[object]'
        foreach ($k in $puntosA.Keys) { $lista = $puntosA[$k]; if ($lista.Count -le 1) { continue }; $u = New-Object 'System.Collections.Generic.List[string]'; foreach ($pt in $lista) { $u.Add($pt.unidad) }; $varios.Add([pscustomobject]@{ identidad = $k; puntos = $lista.Count; unidades = $u -join ' ' }) }
    }
    $sob = 0
    foreach ($k in $puntosA.Keys) { if (-not $esperadoA.identidades.ContainsKey($k)) { $sob += 1 } }
    "$($varios.Count) con varios, $sob sobrantes"
}
Etapa 'Analizar: tramos y balances' {
    $filasP = @($persistidoA.Values)
    $medio = $tss[[int]($tss.Count / 2)]
    $definicion = @(@('antes', $inicioNs, $medio), @('despues', $medio, ($finNs + 1)))
    $cuentas = Nuevo-Diccionario
    $fuentes = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($p in $filasP) {
        [void]$fuentes.Add($p.fuente)
        $ts = [int64]$p.timestamp; $tramo = $null
        foreach ($d in $definicion) { if ($ts -ge $d[1] -and $ts -lt $d[2]) { $tramo = $d[0] } }
        foreach ($f in @($p.fuente, 'total')) { $k = "$f|$tramo|$($p.estado)"; if ($cuentas.ContainsKey($k)) { $cuentas[$k] += 1 } else { $cuentas[$k] = 1 } }
    }
    if ($Version -eq 'antes') {
        $fs = @($filasP | ForEach-Object { $_.fuente } | Sort-Object -Unique)
        $faltaMqtt = @($filasP | Where-Object { $_.fuente -ceq 'mqtt-01' -and $_.estado -ceq 'falta' }).Count
        $correctasModbus = @($filasP | Where-Object { $_.fuente -ceq 'modbus-01' -and $_.estado -ceq 'correcta' }).Count
    } else {
        $fs = @($fuentes | Sort-Object -Unique)
        $faltaMqtt = 0; $correctasModbus = 0
        foreach ($p in $filasP) { if ($p.fuente -ceq 'mqtt-01' -and $p.estado -ceq 'falta') { $faltaMqtt += 1 }; if ($p.fuente -ceq 'modbus-01' -and $p.estado -ceq 'correcta') { $correctasModbus += 1 } }
    }
    "fuentes $($fs -join ','), correctas modbus $correctasModbus, faltan mqtt $faltaMqtt"
}
# Saturación: registros Modbus de 1 h de respuestas (3.600 respuestas de 40
# registros, 144.000 filas), agrupados por respuesta.
$rutaReg = Join-Path $Trabajo 'registros-modbus-sintetico.csv'
$reg = New-Object 'System.Collections.Generic.List[string]'
$reg.Add('"conexion","trama","direccion"')
for ($t = 0; $t -lt 3600; $t++) { for ($d = 0; $d -lt 40; $d++) { $reg.Add("""0"",""$(2 * $t + 2)"",""$d""") } }
[IO.File]::WriteAllLines($rutaReg, $reg)
Etapa 'Analizar: registros Modbus por respuesta (144.000 filas)' {
    $direcciones = New-Object 'System.Collections.Generic.HashSet[string]'
    for ($d = 0; $d -lt 40; $d++) { [void]$direcciones.Add([string]$d) }
    $completas = 0; $incompletas = 0
    if ($Version -eq 'antes') {
        foreach ($g in @(Import-Csv -LiteralPath $rutaReg -Encoding UTF8 | Group-Object { "$($_.conexion)|$($_.trama)" })) {
            $vistas = New-Object 'System.Collections.Generic.HashSet[string]'
            foreach ($r in $g.Group) { [void]$vistas.Add($r.direccion) }
            if ($g.Count -eq 40 -and $vistas.SetEquals($direcciones)) { $completas += 1 } else { $incompletas += 1 }
        }
    } else {
        $porRespuesta = Nuevo-Diccionario
        foreach ($r in (Import-Csv -LiteralPath $rutaReg -Encoding UTF8)) {
            $k = "$($r.conexion)|$($r.trama)"
            if (-not $porRespuesta.ContainsKey($k)) { $porRespuesta[$k] = [pscustomobject]@{ registros = 0; vistas = New-Object 'System.Collections.Generic.HashSet[string]' } }
            $g = $porRespuesta[$k]; $g.registros += 1; [void]$g.vistas.Add($r.direccion)
        }
        foreach ($g in $porRespuesta.Values) { if ($g.registros -eq 40 -and $g.vistas.SetEquals($direcciones)) { $completas += 1 } else { $incompletas += 1 } }
    }
    "$completas completas, $incompletas otras"
}
$tiempos | Export-Csv -LiteralPath (Join-Path $Trabajo "tiempos-$Version.csv") -NoTypeInformation -Encoding UTF8
