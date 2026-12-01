# Herramienta de esta prueba del orquestador (no es un script del repositorio):
# comprueba por otro camino el numerador y el denominador de cada fuente que
# dio porcentaje-persistido.ps1 -CierreGuardado.
#   denominador Modbus: identidades distintas de modbus-01 en lecturas-nucleo.csv
#                       (fuente, origen, timestamp)
#   denominador MQTT:   mensajes del broker (sin el testigo) por 3 campos, y las
#                       identidades distintas (topic, campo, ts del payload)
#   puntos:             count(valor) de cada fuente en InfluxDB dentro de la
#                       ventana de la corrida (Inicio de la ventana a ahora)
#   numerador:          filas "correcta" de cada fuente en persistido.csv
param()
. (Join-Path $PSScriptRoot '..\..\..\..\scripts\comun.ps1')
$c = $PSScriptRoot
$ruta = Archivo $c 'verificacion-por-fuente.txt'
$modbus = New-Object 'System.Collections.Generic.HashSet[string]'
$filasModbus = 0
foreach ($l in (Import-Csv -LiteralPath (Join-Path $c 'lecturas-nucleo.csv') -Encoding UTF8)) {
    if ($l.fuente -ceq 'modbus-01') { $filasModbus += 1; [void]$modbus.Add("$($l.origen)|$($l.timestamp)") }
}
$mensajes = 0
$mqtt = New-Object 'System.Collections.Generic.HashSet[string]'
foreach ($l in [IO.File]::ReadAllLines((Join-Path $c 'mqtt-broker.txt'), [Text.Encoding]::UTF8)) {
    if ($l -cmatch '\A\d+\.\d{9} planta/linea1/testigo-captura-a11 ') { continue }
    $m = [regex]::Match($l, '\A\d+\.\d{9} (?<topic>\S+) (?<payload>\{"ts":"(?<ts>[^"]+)".*\})\z')
    if (-not $m.Success) { throw "línea del broker inesperada: $l" }
    $mensajes += 1
    foreach ($campo in 'presion_bar', 'temperatura_c', 'en_marcha') {
        if ($m.Groups['payload'].Value -notmatch ('"' + $campo + '":')) { throw "falta $campo en: $l" }
        [void]$mqtt.Add("$($m.Groups['topic'].Value)|$campo|$($m.Groups['ts'].Value)")
    }
}
$inicio = Ns-De-Hora (Fila-Unica (Join-Path $c 'linea-de-tiempo.csv') 'evento' 'Inicio de la ventana').hora
$fin = Ns-De-Hora (Hora)
$r = Consultar-Influx-Guardando "SELECT count(valor) FROM telemetria WHERE time >= $inicio AND time <= $fin GROUP BY fuente" (Join-Path $c 'verificacion-por-fuente-influx.json.gz')
$puntos = @{}
foreach ($s in $r.series) { $puntos[$s.tags.fuente] = [int64]$s.values[0][1] }
$correctas = @{ 'modbus-01' = 0; 'mqtt-01' = 0 }; $denominador = @{ 'modbus-01' = 0; 'mqtt-01' = 0 }
foreach ($p in (Import-Csv -LiteralPath (Join-Path $c 'persistido.csv') -Encoding UTF8)) {
    $denominador[$p.fuente] += 1
    if ($p.estado -ceq 'correcta') { $correctas[$p.fuente] += 1 }
}
@(
    "hora: $(Hora)"
    "ventana: $(Hora-De-Ns $inicio) a $(Hora-De-Ns $fin)"
    "modbus-01: lecturas a la entrada del núcleo $filasModbus, identidades distintas $($modbus.Count); persistido.csv: $($correctas['modbus-01']) correctas de $($denominador['modbus-01']); puntos en InfluxDB en la ventana $($puntos['modbus-01'])"
    "mqtt-01: mensajes del broker $mensajes, por 3 campos $($mensajes * 3), identidades distintas $($mqtt.Count); persistido.csv: $($correctas['mqtt-01']) correctas de $($denominador['mqtt-01']); puntos en InfluxDB en la ventana $($puntos['mqtt-01'])"
) | Set-Content -LiteralPath $ruta -Encoding UTF8
Get-Content -LiteralPath $ruta -Encoding UTF8
