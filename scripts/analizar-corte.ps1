# Análisis de una corrida de A12, después de porcentaje-persistido.ps1. No
# recalcula el porcentaje: lo separa por tramos y lo contrasta con una
# consulta completa de InfluxDB. Que se persistió el conjunto lo establece la
# comparación final de porcentaje-persistido.ps1, no el piso de confirmación.
#
# Ventana de la corrida: desde que todas las capturas quedaron listas con los
# simuladores detenidos (evento "Inicio de la ventana" de linea-de-tiempo.csv,
# que escribe corrida-corte.ps1) hasta la hora del cierre guardado
# (cierre-guardado.txt, guardar-cierre.ps1). La fija la corrida, no el
# momento en que se corre el análisis (revisión de Codex del paso 1 de A12).
# Como la corrida arranca con las fuentes quietas y termina después del
# drenaje, todo punto de telemetría con timestamp en la ventana tiene que
# corresponder a una identidad esperada.
#
#   Consulta completa: toda la medición telemetria en la ventana, sin filtrar
#     por fuente ni activo, en tramos de -MinutosPorConsulta. Las respuestas
#     quedan comprimidas en influx-telemetria/.
#   Comprobación cruzada: con esa consulta se recalcula el estado de cada
#     identidad de esperadas.csv y se compara con persistido.csv.
#   Puntos por identidad: una identidad (fuente, activo, variable y timestamp)
#     con puntos en más de una serie (otra unidad) se informa.
#   Sobrantes: puntos de la ventana que no son ninguna identidad esperada.
#   Tramos: por el timestamp de la medición, tomadas antes del corte (antes de
#     la orden del corte), durante (desde esa orden hasta la orden de
#     restablecimiento) y después, y qué proporción apareció correctamente al
#     cierre. Una lectura tomada antes del corte puede haberse escrito después
#     de restablecer la base: el tramo no dice cuándo se escribió.
#   Vaciado de los adaptadores, la misma regla para Modbus y MQTT: las dos
#     últimas muestras tomadas durante el corte (antes de la orden de
#     restablecimiento) tienen pendientes mayor que 0, el mismo arranque y una
#     separación de hasta 15 s (la regla de huecos de A12). Si se cumple, el
#     vaciado es la primera muestra posterior a la orden con pendientes en 0,
#     con el mismo arranque y sin huecos de más de 15 s desde la última muestra
#     anterior, en ms desde la orden de restablecimiento. Resolución: 10 s. Con
#     una sola muestra positiva, observaciones faltantes o un reinicio antes
#     del 0, el tiempo queda vacío y se dice el motivo.
#   Duración del corte: la efectiva, de la orden del corte a la orden de
#     restablecimiento.
#   En una pausa, la escritura tardía (una escritura que InfluxDB completa al
#     reanudarse, después del timeout del cliente) queda indeterminada con esta
#     instrumentación: no se activa el log HTTP de InfluxDB. Se informa lo que
#     sí se acredita: el timeout (primer fallo de escritura), el aumento de
#     reentregas de la persistencia, el primer 204 posterior y un solo punto
#     correcto por identidad.
#   MQTT: identidades faltantes contra el incremento de descartadas del
#     adaptador. El contador no lleva identidades: se comparan cantidades, sin
#     atribuir cada faltante a un descarte.
#   Modbus (si hay registros-modbus.csv, capturar-red.ps1 -Servicio
#     adaptador-modbus): 30 lecturas por cada respuesta completa y exitosa del
#     conjunto observado (los registros del bloque que lee el adaptador),
#     contra las identidades Modbus correctas más los incrementos de
#     descartadas y rechazadas.
#   Primer fallo de escritura de telemetría después de la orden del corte,
#     tal como lo escribió la persistencia (persistencia-corrida.log): muestra
#     el texto del error, no lo clasifica.
#
# Archivos: influx-telemetria/ e influx-telemetria.csv (las consultas),
# tramos.csv, vaciado-adaptadores.csv, analisis-corte.txt, y si hay,
# sobrantes.csv, identidades-varios-puntos.csv y discrepancias-persistido.csv.
#
#   .\scripts\analizar-corte.ps1 -Carpeta $c -Proyecto ensayo-a12
param(
    [Parameter(Mandatory)] [string]$Carpeta,
    [Parameter(Mandatory)] [string]$Proyecto,
    # Por defecto, config\adaptadores\modbus-01.yaml del repositorio.
    [string]$ConfigModbus = '',
    [double]$Tolerancia = 1e-9,
    [int]$MinutosPorConsulta = 5
)
. $PSScriptRoot\comun.ps1
if (-not $ConfigModbus) { $ConfigModbus = Join-Path $PSScriptRoot '..\config\adaptadores\modbus-01.yaml' }
Comprobar-Carpeta $Carpeta
Comprobar-Puertos $Proyecto 'influxdb'
$salidas = @{}
foreach ($n in 'influx-telemetria.csv', 'tramos.csv', 'vaciado-adaptadores.csv', 'analisis-corte.txt', 'sobrantes.csv', 'identidades-varios-puntos.csv', 'discrepancias-persistido.csv') {
    $salidas[$n] = Archivo $Carpeta $n
}
$carpetaRespuestas = Join-Path $Carpeta 'influx-telemetria'
if (Test-Path -LiteralPath $carpetaRespuestas) { throw "La carpeta $carpetaRespuestas ya existe y no se sobrescribe" }
$inconcluso = New-Object 'System.Collections.Generic.List[string]'
$texto = New-Object 'System.Collections.Generic.List[string]'

# Instantes de la corrida.
$inicioNs = [int64](Fila-Unica (Join-Path $Carpeta 'linea-de-tiempo.csv') 'evento' 'Inicio de la ventana').ns
$corteNs = [int64](Fila-Unica (Join-Path $Carpeta 'corte.csv') 'paso' 'Orden del corte').instante_ns
$restNs = Ns-De-Hora (Fila-Unica (Join-Path $Carpeta 'hitos.csv') 'hito' 'Orden de restablecimiento').instante
$rutaCierre = Join-Path $Carpeta 'cierre-guardado.txt'
if (-not (Test-Path -LiteralPath $rutaCierre)) { throw 'Falta cierre-guardado.txt (guardar-cierre.ps1): su hora fija el fin de la ventana' }
$lineaObservado = @(Get-Content -LiteralPath $rutaCierre -Encoding UTF8 | Where-Object { $_.StartsWith('observado: ') })
if ($lineaObservado.Count -ne 1) { throw 'cierre-guardado.txt no tiene una línea observado:' }
$finNs = Ns-De-Hora $lineaObservado[0].Substring(11)
$modoPausa = ((Fila-Unica (Join-Path $Carpeta 'corte.csv') 'paso' 'Orden del corte').detalle -ceq 'docker compose pause influxdb')
$porcentaje = Join-Path $Carpeta 'porcentaje.txt'
if (-not (Test-Path -LiteralPath $porcentaje)) { throw 'Falta porcentaje.txt: correr antes porcentaje-persistido.ps1' }
$estadoPorcentaje = @(Get-Content -LiteralPath $porcentaje -Encoding UTF8 | Where-Object { $_.StartsWith('estado: ') })[0]
if ($estadoPorcentaje -cne 'estado: observado') { $inconcluso.Add("porcentaje-persistido.ps1 no dio un resultado observado ($estadoPorcentaje)") }

# Identidades esperadas y su estado según porcentaje-persistido.ps1.
$esperado = Nuevo-Esperado
foreach ($e in (Import-Csv -LiteralPath (Join-Path $Carpeta 'esperadas.csv') -Encoding UTF8)) {
    $ts = [int64]::Parse($e.timestamp, $Invariante)
    $clave = "$($e.fuente)|$($e.activo)|$($e.variable)|$ts"
    $esperado.identidades[$clave] = [pscustomobject]@{
        clave = $clave; fuente = $e.fuente; activo = $e.activo; variable = $e.variable; unidad = $e.unidad
        timestamp = $ts; valor_esperado = (Leer-Numero $e.valor_esperado 'esperadas.csv'); origen = $e.origen
        valor_lectura = $e.valor_lectura; procedencia = $e.procedencia
    }
}
$persistido = Nuevo-Diccionario
foreach ($p in (Import-Csv -LiteralPath (Join-Path $Carpeta 'persistido.csv') -Encoding UTF8)) {
    $persistido["$($p.fuente)|$($p.activo)|$($p.variable)|$($p.timestamp)"] = $p
}
# Los recorridos de este script son bucles foreach y diccionarios, sin
# tuberías ni Group-Object: con 240.000 filas (el corte de 1 h) el script
# tardaba 45 minutos, y así menos de 2 (scripts/README.md, A12, paso 1).
$fueraDeVentana = 0
foreach ($e in $esperado.identidades.Values) { if ($e.timestamp -lt $inicioNs -or $e.timestamp -gt $finNs) { $fueraDeVentana += 1 } }
if ($fueraDeVentana -gt 0) { $inconcluso.Add("$fueraDeVentana identidades esperadas fuera de la ventana de la corrida") }

# Consulta completa de la medición telemetria en la ventana.
New-Item -ItemType Directory -Path $carpetaRespuestas | Out-Null
$puntos = Nuevo-Diccionario
$series = New-Object 'System.Collections.Generic.HashSet[string]'
$paso = [int64]$MinutosPorConsulta * 60 * 1000000000
$n = 0; $totalPuntos = 0
for ($a = $inicioNs; $a -le $finNs; $a += $paso) {
    $b = [Math]::Min($a + $paso, $finNs + 1)
    $n += 1
    $archivo = 'consulta-{0:D3}.json.gz' -f $n
    $q = "SELECT valor FROM telemetria WHERE time >= $a AND time < $b GROUP BY fuente, activo, variable, unidad"
    $r = Consultar-Influx-Guardando $q (Join-Path $carpetaRespuestas $archivo)
    $enConsulta = 0
    foreach ($s in $r.series) {
        $t = $s.tags
        [void]$series.Add("$($t.fuente)|$($t.activo)|$($t.variable)|$($t.unidad)")
        foreach ($fila in $s.values) {
            $enConsulta += 1
            $clave = "$($t.fuente)|$($t.activo)|$($t.variable)|$([int64]$fila[0])"
            if (-not $puntos.ContainsKey($clave)) { $puntos[$clave] = [System.Collections.Generic.List[object]]::new() }
            $puntos[$clave].Add([pscustomobject]@{ unidad = $t.unidad; valor = [double]$fila[1] })
        }
    }
    $totalPuntos += $enConsulta
    [pscustomobject]@{ archivo = "influx-telemetria/$archivo"; consulta = $q; bytes_sin_comprimir = $r.bytes; puntos = $enConsulta } |
        Export-Csv -LiteralPath $salidas['influx-telemetria.csv'] -Append -NoTypeInformation -Encoding UTF8
}

# Comprobación cruzada con persistido.csv. Los estados que no dependen de los
# puntos (conflicto, anterior al inicio) no se recalculan.
$recalculado = @(Comparar-Identidades $esperado $puntos $Tolerancia)
$discrepancias = New-Object 'System.Collections.Generic.List[object]'
foreach ($r in $recalculado) {
    $k = "$($r.fuente)|$($r.activo)|$($r.variable)|$($r.timestamp)"
    $p = $persistido[$k]
    if (-not $p) { $discrepancias.Add([pscustomobject]@{ identidad = $k; persistido = 'no está'; consulta_completa = $r.estado }); continue }
    if ($p.estado -cin @('conflicto', 'anterior al inicio')) { continue }
    if ($p.estado -cne $r.estado) { $discrepancias.Add([pscustomobject]@{ identidad = $k; persistido = $p.estado; consulta_completa = $r.estado }) }
}
if ($persistido.Count -ne $esperado.identidades.Count) { $inconcluso.Add("persistido.csv tiene $($persistido.Count) filas y esperadas.csv $($esperado.identidades.Count)") }
if ($discrepancias.Count -gt 0) {
    $discrepancias | Export-Csv -LiteralPath $salidas['discrepancias-persistido.csv'] -NoTypeInformation -Encoding UTF8
    $inconcluso.Add("$($discrepancias.Count) identidades con otro estado en la consulta completa")
}

# Puntos por identidad y sobrantes.
$varios = New-Object 'System.Collections.Generic.List[object]'
foreach ($k in $puntos.Keys) {
    $lista = $puntos[$k]
    if ($lista.Count -le 1) { continue }
    $unidadesDe = [System.Collections.Generic.List[string]]::new()
    foreach ($pt in $lista) { $unidadesDe.Add($pt.unidad) }
    $varios.Add([pscustomobject]@{ identidad = $k; puntos = $lista.Count; unidades = $unidadesDe -join ' ' })
}
if ($varios.Count -gt 0) { $varios | Export-Csv -LiteralPath $salidas['identidades-varios-puntos.csv'] -NoTypeInformation -Encoding UTF8 }
$sobrantes = New-Object 'System.Collections.Generic.List[object]'
foreach ($k in $puntos.Keys) {
    if ($esperado.identidades.ContainsKey($k)) { continue }
    $partes = $k.Split('|')
    foreach ($pt in $puntos[$k]) {
        $sobrantes.Add([pscustomobject]@{ fuente = $partes[0]; activo = $partes[1]; variable = $partes[2]; unidad = $pt.unidad; timestamp = $partes[3]; hora = Hora-De-Ns ([int64]$partes[3]); valor = Texto-Real $pt.valor })
    }
}
if ($sobrantes.Count -gt 0) { $sobrantes | Sort-Object timestamp | Export-Csv -LiteralPath $salidas['sobrantes.csv'] -NoTypeInformation -Encoding UTF8 }

# Tramos por el timestamp de la medición, con el estado de persistido.csv.
$tramos = New-Object 'System.Collections.Generic.List[object]'
$definicion = @(
    @('antes del corte', $inicioNs, $corteNs),
    @('durante el corte', $corteNs, $restNs),
    @('después del restablecimiento', $restNs, ($finNs + 1))
)
$filasPersistido = @($persistido.Values)
# Una sola pasada: cuenta por fuente (y total), tramo y estado.
$cuentas = Nuevo-Diccionario
$fuentes = New-Object 'System.Collections.Generic.HashSet[string]'
foreach ($p in $filasPersistido) {
    [void]$fuentes.Add($p.fuente)
    $ts = [int64]$p.timestamp
    $tramo = $null
    foreach ($d in $definicion) { if ($ts -ge $d[1] -and $ts -lt $d[2]) { $tramo = $d[0] } }
    if (-not $tramo) { continue }  # fuera de la ventana: ya informado arriba
    $estadoFila = $p.estado
    if ($estadoFila -cnotin @('correcta', 'falta')) { $estadoFila = 'otras' }
    foreach ($f in @($p.fuente, 'total')) {
        $k = "$f|$tramo|$estadoFila"
        if ($cuentas.ContainsKey($k)) { $cuentas[$k] += 1 } else { $cuentas[$k] = 1 }
    }
}
function Cuenta([string]$Clave) { if ($cuentas.ContainsKey($Clave)) { [int]$cuentas[$Clave] } else { 0 } }
foreach ($f in @(@($fuentes | Sort-Object -Unique) + 'total')) {
    foreach ($d in $definicion) {
        $correctas = Cuenta "$f|$($d[0])|correcta"
        $falta = Cuenta "$f|$($d[0])|falta"
        $otras = Cuenta "$f|$($d[0])|otras"
        $total = $correctas + $falta + $otras
        $pct = 'sin denominador'
        if ($total -gt 0) { $pct = Texto-Real ([Math]::Round(100.0 * $correctas / $total, 3)) }
        $tramos.Add([pscustomobject]@{
            fuente = $f; tramo = $d[0]; desde = Hora-De-Ns $d[1]; hasta = Hora-De-Ns ($d[2] - 1)
            esperadas = $total; correctas = $correctas; porcentaje = $pct; falta = $falta; otras = $otras
        })
    }
}
$tramos | Export-Csv -LiteralPath $salidas['tramos.csv'] -NoTypeInformation -Encoding UTF8

# Vaciado de los adaptadores.
$vaciado = New-Object 'System.Collections.Generic.List[object]'
foreach ($comp in 'adaptador-modbus-01', 'adaptador-mqtt-01') {
    $q = "SELECT pendientes, arranque FROM contadores WHERE componente='$comp' AND time >= $corteNs AND time <= $finNs"
    $r = Consultar-Influx-Guardando $q (Join-Path $carpetaRespuestas "pendientes-$comp.json.gz")
    $m = @()
    if ($r.series.Count -gt 0) { $m = @($r.series[0].values) }
    # Una sola muestra positiva no alcanza: puede ser una consulta en curso
    # cuando se tomó la muestra. En la prueba del orquestador del 30/11/2026,
    # el adaptador Modbus mostró 30 pendientes (las 30 lecturas de una
    # consulta) en la última muestra antes del restablecimiento y 0 en las
    # anteriores, y la regla anterior, de una muestra, informó un vaciado de
    # 2554 ms. Hacen falta las dos últimas muestras del corte con pendientes
    # mayor que 0, del mismo arranque y separadas hasta 15 s. Después, la
    # continuidad: mismo arranque (si el adaptador se reinició, sus pendientes
    # se perdieron con el buffer) y ningún hueco de más de 15 s hasta el 0.
    $hueco = [int64]15000000000
    $antes = [System.Collections.Generic.List[object]]::new()
    $despues = [System.Collections.Generic.List[object]]::new()
    $maximo = 0
    foreach ($fila in $m) {
        $x = [pscustomobject]@{ t = [int64]$fila[0]; v = [int64]$fila[1]; arranque = "$($fila[2])" }
        if ($x.v -gt $maximo) { $maximo = $x.v }
        if ($x.t -lt $restNs) { $antes.Add($x) } else { $despues.Add($x) }
    }
    $vacio = $null; $ultimas = ''
    if ($m.Count -eq 0) { $detalle = 'sin observación (ninguna muestra desde la orden del corte)' }
    elseif ($antes.Count -eq 0) { $detalle = 'sin observación (ninguna muestra entre la orden del corte y la del restablecimiento)' }
    elseif ($antes[$antes.Count - 1].v -eq 0) { $detalle = 'sin pendientes al ordenar el restablecimiento (última muestra anterior en 0)' }
    elseif ($antes.Count -eq 1 -or $antes[$antes.Count - 2].v -eq 0) {
        $detalle = "sin tiempo: una sola muestra positiva antes del restablecimiento ($($antes[$antes.Count - 1].v)); puede ser una consulta en curso"
    }
    else {
        $a = $antes[$antes.Count - 2]; $u = $antes[$antes.Count - 1]
        $ultimas = "$($a.v) y $($u.v)"
        if ($a.arranque -cne $u.arranque) { $detalle = "sin tiempo: el adaptador se reinició entre las dos últimas muestras anteriores al restablecimiento ($ultimas)" }
        elseif ($u.t - $a.t -gt $hueco) { $detalle = "sin tiempo: las dos últimas muestras anteriores al restablecimiento ($ultimas) están separadas por $(Texto-Real (($u.t - $a.t) / 1e9)) s, más de 15 s" }
        elseif ($despues.Count -eq 0) { $detalle = "sin observación (ninguna muestra posterior a la orden de restablecimiento; dos últimas anteriores: $ultimas)" }
        else {
            $detalle = $null
            $previa = $u
            foreach ($x in $despues) {
                if ($x.arranque -cne $u.arranque) { $detalle = "no es vaciado: el adaptador se reinició antes de observar el 0 (arranque $($u.arranque) antes, otro en la muestra de las $(Hora-De-Ns $x.t)); dos últimas anteriores: $ultimas"; break }
                if ($x.t - $previa.t -gt $hueco) { $detalle = "sin tiempo: faltan observaciones (hueco de $(Texto-Real (($x.t - $previa.t) / 1e9)) s antes de observar el 0); dos últimas anteriores: $ultimas"; break }
                if ($x.v -eq 0) { $vacio = $x.t; break }
                $previa = $x
            }
            if ($null -ne $vacio) { $detalle = "vació (dos últimas muestras anteriores al restablecimiento: $ultimas, mismo arranque)" }
            elseif ($null -eq $detalle) { $detalle = "no volvió a 0 dentro de la ventana (dos últimas anteriores: $ultimas)" }
        }
    }
    $vaciado.Add([pscustomobject]@{
        componente = $comp; muestras = $m.Count; maximo_pendientes = $maximo
        dos_ultimas_antes_del_restablecimiento = $ultimas
        primera_en_0_desde_el_restablecimiento = $(if ($vacio) { Hora-De-Ns $vacio } else { '' })
        desde_orden_de_restablecimiento_ms = $(if ($vacio) { [string][Math]::Round(($vacio - $restNs) / 1e6) } else { '' })
        resultado = $detalle
    })
}
$vaciado | Export-Csv -LiteralPath $salidas['vaciado-adaptadores.csv'] -NoTypeInformation -Encoding UTF8

# Balances con los contadores de inicio y de fin.
$ci = Leer-Contadores (Join-Path $Carpeta 'contadores-inicio.csv')
$cf = Leer-Contadores (Join-Path $Carpeta 'contadores-fin.csv')
$faltaMqtt = 0
$correctasModbus = 0
foreach ($p in $filasPersistido) {
    if ($p.fuente -ceq 'mqtt-01' -and $p.estado -ceq 'falta') { $faltaMqtt += 1 }
    if ($p.fuente -ceq 'modbus-01' -and $p.estado -ceq 'correcta') { $correctasModbus += 1 }
}
$descMqtt = Incremento $ci $cf 'adaptador-mqtt-01|' 'descartadas'
$lineaMqtt = "MQTT: $faltaMqtt identidades faltantes; incremento de descartadas del adaptador: "
if ($descMqtt.observado) { $lineaMqtt += "$($descMqtt.valor) (las cantidades $(if ($descMqtt.valor -eq $faltaMqtt) { 'coinciden' } else { 'no coinciden' }); el contador no dice cuáles)" }
else { $lineaMqtt += $descMqtt.nota }

$lineaModbus = 'Modbus: sin captura del adaptador (balance no calculado)'
$rutaRegistros = Join-Path $Carpeta 'registros-modbus.csv'
$hayCapturaModbus = Test-Path -LiteralPath (Join-Path $Carpeta 'captura-adaptador-modbus.txt')
if ($hayCapturaModbus -and -not (Test-Path -LiteralPath $rutaRegistros)) {
    $lineaModbus = 'Modbus: la captura del adaptador no tiene registros decodificados (decodificación pendiente: decodificar-captura.ps1)'
    $inconcluso.Add('decodificación pendiente de la captura Modbus del adaptador')
}
if (Test-Path -LiteralPath $rutaRegistros) {
    # Estado efectivo: si la decodificación se hizo después, el de
    # decodificacion-adaptador-modbus.txt (Estado-Captura, comun.ps1).
    $completaModbus = Estado-Captura $Carpeta 'captura-adaptador-modbus.txt'
    if ($completaModbus -cne 'si') { $inconcluso.Add("la captura Modbus del adaptador no está completa ($completaModbus)") }
    $bloque = Leer-Bloque-Modbus $ConfigModbus
    $direcciones = New-Object 'System.Collections.Generic.HashSet[string]'
    for ($d = $bloque.inicio; $d -lt $bloque.inicio + $bloque.cantidad; $d++) { [void]$direcciones.Add([string]$d) }
    $completas = 0; $incompletas = 0
    # Registros por respuesta (conexión y trama): cuántos y qué direcciones.
    $porRespuesta = Nuevo-Diccionario
    foreach ($r in (Import-Csv -LiteralPath $rutaRegistros -Encoding UTF8)) {
        $k = "$($r.conexion)|$($r.trama)"
        if (-not $porRespuesta.ContainsKey($k)) { $porRespuesta[$k] = [pscustomobject]@{ registros = 0; vistas = [System.Collections.Generic.HashSet[string]]::new() } }
        $g = $porRespuesta[$k]
        $g.registros += 1
        [void]$g.vistas.Add($r.direccion)
    }
    foreach ($g in $porRespuesta.Values) {
        if ($g.registros -eq $bloque.cantidad -and $g.vistas.SetEquals($direcciones)) { $completas += 1 } else { $incompletas += 1 }
    }
    $lecturasRed = $completas * $bloque.variables
    $desc = Incremento $ci $cf 'adaptador-modbus-01|' 'descartadas'
    $rech = Incremento $ci $cf 'adaptador-modbus-01|' 'rechazadas'
    $leid = Incremento $ci $cf 'adaptador-modbus-01|' 'leidas'
    $lineaModbus = "Modbus: $completas respuestas completas y exitosas en la red del adaptador ($incompletas otras), $lecturasRed lecturas ($($bloque.variables) por respuesta); identidades correctas $correctasModbus"
    if ($desc.observado -and $rech.observado) {
        $suma = $correctasModbus + $desc.valor + $rech.valor
        $lineaModbus += " + descartadas $($desc.valor) + rechazadas $($rech.valor) = $suma ($(if ($suma -eq $lecturasRed) { 'coincide' } else { 'no coincide' }) con las lecturas de la red)"
    }
    else { $lineaModbus += "; descartadas: $($desc.nota) $($rech.nota)"; $inconcluso.Add('sin observación de los contadores del adaptador Modbus para el balance') }
    if ($leid.observado) { $lineaModbus += "; incremento de leidas del adaptador $($leid.valor)" }
}

# Primer fallo de escritura de telemetría después de la orden del corte.
$lineaFallo = 'primer fallo de escritura después del corte: sin observación (falta persistencia-corrida.log)'
$rutaLog = Join-Path $Carpeta 'persistencia-corrida.log'
if (Test-Path -LiteralPath $rutaLog) {
    $lineaFallo = 'primer fallo de escritura después del corte: no está en persistencia-corrida.log'
    foreach ($l in [IO.File]::ReadAllLines($rutaLog, [Text.Encoding]::UTF8)) {
        $m = [regex]::Match($l, '\A(?<t>\S+) .*\btelemetria: (?<texto>escritura fallida.*)\z')
        if (-not $m.Success) { continue }
        $t = Ns-De-Docker $m.Groups['t'].Value
        if ($t -ge $corteNs) { $lineaFallo = "primer fallo de escritura después del corte: $(Hora-De-Ns $t) ($([Math]::Round(($t - $corteNs) / 1e6)) ms desde la orden del corte): $($m.Groups['texto'].Value)"; break }
    }
}

$lineaDuracion = "duración efectiva del corte: $(Texto-Real ([Math]::Round(($restNs - $corteNs) / 1e9, 1))) s (de la orden del corte a la orden de restablecimiento; la pedida está en corrida-corte.txt)"
$lineasPausa = @()
if ($modoPausa) {
    $reent = Incremento $ci $cf 'persistencia|telemetria' 'reentregas'
    $textoReent = if ($reent.observado) { "aumento de reentregas de la persistencia: $($reent.valor)" } else { "reentregas de la persistencia: $($reent.nota)" }
    $hito204 = @(Import-Csv -LiteralPath (Join-Path $Carpeta 'hitos.csv') -Encoding UTF8 | Where-Object { $_.hito -ceq 'Telemetría volvió a escribirse' })
    $texto204 = if ($hito204.Count -eq 1) { "primer 204 posterior: $($hito204[0].instante) ($($hito204[0].desde_orden_ms) ms desde la orden de restablecimiento)" } else { 'primer 204 posterior: sin observación en hitos.csv' }
    $unPunto = 0
    foreach ($p in $filasPersistido) {
        if ($p.estado -cne 'correcta') { continue }
        $k = "$($p.fuente)|$($p.activo)|$($p.variable)|$($p.timestamp)"
        if ($puntos.ContainsKey($k) -and $puntos[$k].Count -eq 1) { $unPunto += 1 }
    }
    $lineasPausa += 'escritura tardía (pausa): indeterminada con esta instrumentación (no se activa el log HTTP de InfluxDB). Lo que se acredita:'
    $lineasPausa += "   timeout: $($lineaFallo -replace '\Aprimer fallo de escritura después del corte: ', '')"
    $lineasPausa += "   $textoReent"
    $lineasPausa += "   $texto204"
    $lineasPausa += "   identidades correctas con un solo punto: $unPunto; con más de un punto: $($varios.Count); sobrantes: $($sobrantes.Count)"
}

$estado = 'observado'
if ($inconcluso.Count -gt 0) { $estado = 'INCONCLUSO: ' + ($inconcluso -join '; ') }
$texto.Add("estado: $estado")
$texto.Add("calculado: $(Hora)")
$texto.Add("ventana: de $(Hora-De-Ns $inicioNs) a $(Hora-De-Ns $finNs); orden del corte $(Hora-De-Ns $corteNs); orden de restablecimiento $(Hora-De-Ns $restNs)")
$texto.Add($lineaDuracion)
$texto.Add("porcentaje-persistido.ps1: $estadoPorcentaje")
$texto.Add("consulta completa: $n consultas, $totalPuntos puntos en $($series.Count) series")
$texto.Add("comprobación cruzada con persistido.csv: $($discrepancias.Count) identidades con otro estado")
$texto.Add("identidades con puntos en más de una serie: $($varios.Count)")
$texto.Add("puntos sobrantes (en la ventana y fuera del conjunto esperado): $($sobrantes.Count)")
foreach ($t in $tramos) {
    $pct = if ($t.esperadas -gt 0) { "$($t.porcentaje) %" } else { 'sin denominador' }
    $texto.Add("tramo $($t.tramo), $($t.fuente): $($t.correctas) de $($t.esperadas) correctas ($pct), falta $($t.falta), otros estados $($t.otras)")
}
foreach ($v in $vaciado) {
    $l = "vaciado de $($v.componente): $($v.resultado); máximo de pendientes $($v.maximo_pendientes)"
    if ($v.primera_en_0_desde_el_restablecimiento) { $l += "; primera en 0 $($v.primera_en_0_desde_el_restablecimiento) ($($v.desde_orden_de_restablecimiento_ms) ms desde la orden de restablecimiento)" }
    $texto.Add($l)
}
$texto.Add($lineaMqtt)
$texto.Add($lineaModbus)
$texto.Add($lineaFallo)
foreach ($l in $lineasPausa) { $texto.Add($l) }
$texto | Set-Content -LiteralPath $salidas['analisis-corte.txt'] -Encoding UTF8
$texto
