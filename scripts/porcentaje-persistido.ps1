# Porcentaje de mensajes correctamente persistidos (VII.B; A11). Compara un
# conjunto esperado de identidades (A5, 5.3: fuente, activo, variable y
# timestamp) con los puntos de InfluxDB.
#
#   porcentaje = 100 x identidades esperadas encontradas con la misma unidad,
#                el mismo timestamp y el valor dentro de la tolerancia
#              / identidades esperadas únicas y válidas
#
# De dónde sale lo esperado, siempre con el mapeo del repositorio y nunca con
# el evento que produjo el núcleo:
#   - fuente MQTT: mqtt-broker.txt (capturar-mqtt.ps1), lo que publicó la
#     fuente, antes del adaptador, con las reglas del adaptador para armar
#     las lecturas. Los mensajes testigo de la captura se apartan;
#   - las demás fuentes (Modbus): lecturas-nucleo.csv (capturar-red.ps1), lo
#     que entró al núcleo. En Modbus la identidad nace en el adaptador, que
#     pone el timestamp al leer: no hay un conjunto anterior que observar.
# Si no hay captura del broker, lecturas-nucleo.csv da lo esperado de todas las
# fuentes. Cada captura tiene que decir "completa: si".
#
# El resultado queda INCONCLUSO, con el motivo, si:
#   - hay identidades en conflicto (la misma identidad con dos valores);
#   - hay identidades con timestamp anterior al inicio de la corrida (el
#     arranque de la primera captura): un punto de otra corrida con la misma
#     identidad contaría como persistido. No se aplica a los payloads que
#     publicar-mqtt.ps1 publicó en esta carpeta, que comprobó sin puntos
#     previos antes de publicar;
#   - hay mensajes del broker que el script no pudo interpretar;
#   - no se pudo cerrar la observación (abajo).
#
# Cierre de la observación, antes de consultar: los simuladores del proyecto
# tienen que estar detenidos (docker compose stop), cada adaptador del
# proyecto tiene que haber publicado después una muestra de contadores con
# pendientes en 0 (ya entregó todo al núcleo) y recién entonces se lee la
# última secuencia de TELEMETRIA y se espera a que el piso de confirmación del
# consumidor persistencia la alcance.
#
# Archivos:
#   esperadas.csv        el conjunto esperado (denominador)
#   persistido.csv       cada identidad esperada con su estado: correcta, falta,
#                        unidad distinta, valor distinto, conflicto o anterior al inicio
#   faltantes.csv        las que no están correctas
#   no-validas.csv       lecturas que el núcleo rechazaría (fuera del denominador)
#   no-interpretados.csv mensajes del broker que el script no pudo leer
#   cruce-mqtt.csv       identidades MQTT vistas en el broker y no a la entrada
#                        del núcleo, o al revés (solo con las dos capturas)
#   cierre.csv           simuladores, adaptadores y piso de confirmación
#   porcentaje.txt       el resumen por fuente y total
#
#   .\scripts\porcentaje-persistido.ps1 -Carpeta $c -Proyecto ensayo-a11
param(
    [Parameter(Mandatory)] [string]$Carpeta,
    [Parameter(Mandatory)] [string]$Proyecto,
    # Por defecto, config\mapeos del repositorio.
    [string]$Mapeos = '',
    # Fuente y campo del timestamp del adaptador MQTT (config/adaptadores/mqtt-01.yaml).
    [string]$FuenteMqtt = 'mqtt-01',
    [string]$CampoTimestamp = 'ts',
    [double]$Tolerancia = 1e-9,
    [int]$EsperaMaximaSegundos = 120
)
. $PSScriptRoot\comun.ps1
# En PowerShell 5.1, $PSScriptRoot está vacío en los valores por defecto de
# param: el valor se completa acá.
if (-not $Mapeos) { $Mapeos = Join-Path $PSScriptRoot '..\config\mapeos' }
Comprobar-Carpeta $Carpeta
Comprobar-Puertos $Proyecto

$salidas = @{}
foreach ($n in 'esperadas.csv', 'persistido.csv', 'faltantes.csv', 'no-validas.csv', 'no-interpretados.csv', 'cruce-mqtt.csv', 'cierre.csv', 'porcentaje.txt') {
    $salidas[$n] = Archivo $Carpeta $n
}
$inconcluso = New-Object 'System.Collections.Generic.List[string]'

# Devuelve el valor de una línea "clave: valor" de un archivo de la captura.
function Leer-Linea([string]$Info, [string]$Clave) {
    $ruta = Join-Path $Carpeta $Info
    if (-not (Test-Path -LiteralPath $ruta)) { throw "Falta ${Info}: sin él no se sabe si la captura está completa" }
    $l = @(Get-Content -LiteralPath $ruta -Encoding UTF8 | Where-Object { $_.StartsWith("${Clave}: ") })
    if ($l.Count -ne 1) { throw "$Info no tiene una línea '${Clave}:'" }
    $l[0].Substring($Clave.Length + 2)
}
function Exigir-Completa([string]$Info) {
    $v = Leer-Linea $Info 'completa'
    if ($v -cne 'si') { throw "La captura de $Info no está completa ($v): el conjunto esperado no se puede armar" }
}
# Inicio de una captura: la hora en que se ordenó arrancarla, que es anterior a
# todo lo capturado. La línea puede seguir con una aclaración entre paréntesis.
function Inicio-De([string]$Info) { Ns-De-Hora ((Leer-Linea $Info 'inicio') -replace ' \(.*\)\z', '') }

$mapeo = Leer-Mapeo $Mapeos
$esperado = Nuevo-Esperado
$rutaLecturas = Join-Path $Carpeta 'lecturas-nucleo.csv'
$rutaBroker = Join-Path $Carpeta 'mqtt-broker.txt'
$hayLecturas = Test-Path -LiteralPath $rutaLecturas
$hayBroker = Test-Path -LiteralPath $rutaBroker
if (-not $hayLecturas -and -not $hayBroker) { throw "No hay lecturas-nucleo.csv ni mqtt-broker.txt en $Carpeta" }
$inicios = @()

# Identidades MQTT a la entrada del núcleo, para el cruce con el broker.
$mqttEnNucleo = New-Object 'System.Collections.Generic.HashSet[string]'
$lecturasNucleo = 0
if ($hayLecturas) {
    Exigir-Completa 'captura-nucleo.txt'
    $inicios += Inicio-De 'captura-nucleo.txt'
    foreach ($l in (Import-Csv -LiteralPath $rutaLecturas -Encoding UTF8)) {
        $lecturasNucleo += 1
        $valor = Leer-Numero $l.valor "lecturas-nucleo.csv, valor"
        $ts = [int64]::Parse($l.timestamp, $Invariante)
        if ($hayBroker -and $l.fuente -ceq $FuenteMqtt) {
            [void]$mqttEnNucleo.Add("$($l.origen)|$ts")
            continue
        }
        Agregar-Lectura $esperado $mapeo $l.fuente $l.origen $valor $ts 'entrada del núcleo'
    }
}

# Payloads que publicar-mqtt.ps1 publicó en esta carpeta, después de comprobar
# que sus identidades no tenían puntos previos.
$comprobados = New-Object 'System.Collections.Generic.HashSet[string]'
$rutaPublicaciones = Join-Path $Carpeta 'publicaciones.csv'
if (Test-Path -LiteralPath $rutaPublicaciones) {
    foreach ($p in (Import-Csv -LiteralPath $rutaPublicaciones -Encoding UTF8)) {
        [void]$comprobados.Add([IO.File]::ReadAllText((Join-Path $Carpeta $p.archivo), [Text.Encoding]::UTF8))
    }
}

$mqttEnBroker = New-Object 'System.Collections.Generic.HashSet[string]'
$noInterpretados = New-Object 'System.Collections.Generic.List[object]'
$mensajes = 0
$testigos = 0
$sinLecturas = 0
$rechazosLocales = 0
if ($hayBroker) {
    Exigir-Completa 'mqtt-broker-info.txt'
    $inicios += Inicio-De 'mqtt-broker-info.txt'
    foreach ($linea in [IO.File]::ReadAllLines($rutaBroker, [Text.Encoding]::UTF8)) {
        $m = [regex]::Match($linea, '\A\d+\.\d{9} (?<topic>\S+) (?<payload>.*)\z')
        if (-not $m.Success) { throw "Línea de mqtt-broker.txt sin la forma esperada: $linea" }
        $topic = $m.Groups['topic'].Value
        $payload = $m.Groups['payload'].Value
        if ($topic -ceq $TopicTestigo) { $testigos += 1; continue }
        $mensajes += 1
        $p = Lecturas-De-Payload $topic $payload $CampoTimestamp
        if (-not $p.interpretado) {
            $noInterpretados.Add([pscustomobject]@{ linea = $linea; motivo = $p.motivo })
            continue
        }
        $rechazosLocales += $p.rechazos
        if ($p.lecturas.Count -eq 0) { $sinLecturas += 1 }
        $procedencia = 'broker'
        if ($comprobados.Contains($payload)) { $procedencia = 'publicación comprobada' }
        foreach ($l in $p.lecturas) {
            [void]$mqttEnBroker.Add("$($l.origen)|$($l.timestamp)")
            Agregar-Lectura $esperado $mapeo $FuenteMqtt $l.origen $l.valor $l.timestamp $procedencia
        }
    }
}
$inicioNs = ($inicios | Measure-Object -Minimum).Minimum

# Cierre. Cada paso deja una fila en cierre.csv.
function Anotar-Cierre([string]$Paso, [string]$Detalle) {
    [pscustomobject]@{ hora = Hora; paso = $Paso; detalle = $Detalle } |
        Export-Csv -LiteralPath $salidas['cierre.csv'] -Append -NoTypeInformation -Encoding UTF8
}
$cierre = 'alcanzado'
$contenedores = @(Contenedores $Proyecto)
$detenidoNs = $null
foreach ($s in 'simulador-modbus', 'simulador-mqtt') {
    $sim = @($contenedores | Where-Object { $_.Config.Labels.'com.docker.compose.service' -eq $s })
    if ($sim.Count -eq 0) { continue }
    if ($sim[0].State.Running) {
        Anotar-Cierre 'simulador' "$s sigue corriendo"
        $cierre = 'no alcanzado'
        $inconcluso.Add("el $s sigue corriendo: puede quedar telemetría sin entregar")
        continue
    }
    $finNs = Rfc3339-A-Ns $sim[0].State.FinishedAt
    if ($null -eq $finNs) { throw "No se pudo leer la hora en que se detuvo ${s}: $($sim[0].State.FinishedAt)" }
    Anotar-Cierre 'simulador' "$s detenido a las $(Hora-De-Ns $finNs)"
    if ($null -eq $detenidoNs -or $finNs -gt $detenidoNs) { $detenidoNs = $finNs }
}
$adaptadores = @{ 'adaptador-modbus' = 'adaptador-modbus-01'; 'adaptador-mqtt' = 'adaptador-mqtt-01' }
if ($cierre -eq 'alcanzado') {
    foreach ($s in $adaptadores.Keys) {
        if (@($contenedores | Where-Object { $_.Config.Labels.'com.docker.compose.service' -eq $s }).Count -eq 0) { continue }
        $componente = $adaptadores[$s]
        $desde = $detenidoNs
        if ($null -eq $desde) { $desde = Ns-De-Hora (Hora) }
        $limite = (Get-Date).AddSeconds($EsperaMaximaSegundos)
        $ultimo = $null
        do {
            $serie = @(Consultar-Influx "SELECT pendientes FROM contadores WHERE componente='$componente' AND time > $desde ORDER BY time DESC LIMIT 1")
            if ($serie.Count -gt 0 -and $serie[0]) { $ultimo = [int64]$serie[0].values[0][1] }
            if ($ultimo -eq 0) { break }
            Start-Sleep -Seconds 2
        } while ((Get-Date) -lt $limite)
        if ($ultimo -eq 0) { Anotar-Cierre 'adaptador' "$componente con pendientes en 0 después de detener los simuladores" }
        else {
            $texto = 'sin muestra posterior'
            if ($null -ne $ultimo) { $texto = "pendientes $ultimo en la última muestra" }
            Anotar-Cierre 'adaptador' "${componente}: $texto"
            $cierre = 'no alcanzado'
            $inconcluso.Add("$componente no informó pendientes en 0 después de detener los simuladores ($texto)")
        }
    }
}
$objetivo = $null
if ($cierre -eq 'alcanzado') {
    $limite = (Get-Date).AddSeconds($EsperaMaximaSegundos)
    $piso = $null
    do {
        $t = @(Leer-Jsz | Where-Object { $_.name -ceq 'TELEMETRIA' })
        $piso = $null
        if ($t.Count -eq 1) {
            if ($null -eq $objetivo) { $objetivo = [int64]$t[0].state.last_seq }
            $cons = @($t[0].consumer_detail | Where-Object { $_.name -ceq 'persistencia' })
            if ($cons.Count -eq 1 -and $null -ne $cons[0].ack_floor.stream_seq) { $piso = [int64]$cons[0].ack_floor.stream_seq }
        }
        Anotar-Cierre 'piso de confirmación' "objetivo $objetivo, piso $piso"
        if ($null -ne $objetivo -and $null -ne $piso -and $piso -ge $objetivo) { break }
        Start-Sleep -Milliseconds 500
    } while ((Get-Date) -lt $limite)
    if ($null -eq $objetivo) { $cierre = 'no alcanzado'; $inconcluso.Add('sin observación del stream TELEMETRIA') }
    elseif ($null -eq $piso) { $cierre = 'no alcanzado'; $inconcluso.Add('sin observación del consumidor persistencia') }
    elseif ($piso -lt $objetivo) { $cierre = 'no alcanzado'; $inconcluso.Add("la persistencia no confirmó hasta la secuencia $objetivo en $EsperaMaximaSegundos s") }
}

$puntos = Consultar-Puntos $esperado
$resultado = @(Comparar-Identidades $esperado $puntos $Tolerancia $inicioNs)

@($esperado.identidades.Values | ForEach-Object {
    [pscustomobject]@{
        fuente = $_.fuente; activo = $_.activo; variable = $_.variable; unidad = $_.unidad
        timestamp = [string]$_.timestamp; valor_esperado = Texto-Real $_.valor_esperado
        origen = $_.origen; valor_lectura = Texto-Real $_.valor_lectura; procedencia = $_.procedencia
    }
}) | Export-Csv -LiteralPath $salidas['esperadas.csv'] -NoTypeInformation -Encoding UTF8
$resultado | Export-Csv -LiteralPath $salidas['persistido.csv'] -NoTypeInformation -Encoding UTF8
$faltantes = @($resultado | Where-Object { $_.estado -cne 'correcta' })
if ($faltantes.Count -gt 0) { $faltantes | Export-Csv -LiteralPath $salidas['faltantes.csv'] -NoTypeInformation -Encoding UTF8 }
if ($esperado.no_validas.Count -gt 0) { $esperado.no_validas | Export-Csv -LiteralPath $salidas['no-validas.csv'] -NoTypeInformation -Encoding UTF8 }
if ($noInterpretados.Count -gt 0) {
    $noInterpretados | Export-Csv -LiteralPath $salidas['no-interpretados.csv'] -NoTypeInformation -Encoding UTF8
    $inconcluso.Add("$($noInterpretados.Count) mensajes del broker que el script no pudo interpretar")
}
$nConflictos = @($resultado | Where-Object { $_.estado -ceq 'conflicto' }).Count
if ($nConflictos -gt 0) { $inconcluso.Add("$nConflictos identidades en conflicto (la misma identidad con dos valores)") }
$nAnteriores = @($resultado | Where-Object { $_.estado -ceq 'anterior al inicio' }).Count
if ($nAnteriores -gt 0) { $inconcluso.Add("$nAnteriores identidades con timestamp anterior al inicio de la corrida ($(Hora-De-Ns $inicioNs))") }

# Cruce de las dos observaciones de la fuente MQTT: muestra si algo publicado
# no llegó al núcleo. En los bordes de las ventanas de captura es esperable
# alguna diferencia, por eso cada fila lleva su timestamp.
$cruce = New-Object 'System.Collections.Generic.List[object]'
if ($hayBroker -and $hayLecturas) {
    foreach ($k in $mqttEnBroker) { if (-not $mqttEnNucleo.Contains($k)) { $cruce.Add([pscustomobject]@{ identidad = $k; visto_en = 'solo broker' }) } }
    foreach ($k in $mqttEnNucleo) { if (-not $mqttEnBroker.Contains($k)) { $cruce.Add([pscustomobject]@{ identidad = $k; visto_en = 'solo entrada del núcleo' }) } }
    if ($cruce.Count -gt 0) { $cruce | Export-Csv -LiteralPath $salidas['cruce-mqtt.csv'] -NoTypeInformation -Encoding UTF8 }
}

function Linea-Resumen([string]$Nombre, $Filas) {
    $total = @($Filas).Count
    $correctas = @($Filas | Where-Object { $_.estado -ceq 'correcta' }).Count
    $porcentaje = 'sin denominador (no hay identidades esperadas)'
    if ($total -gt 0) { $porcentaje = ([Math]::Round(100.0 * $correctas / $total, 3)).ToString($Invariante) + ' %' }
    $estados = (@('falta', 'unidad distinta', 'valor distinto', 'conflicto', 'anterior al inicio') | ForEach-Object { $e = $_; "${e}: $(@($Filas | Where-Object { $_.estado -ceq $e }).Count)" }) -join ', '
    "${Nombre}: $correctas de $total identidades esperadas, $porcentaje ($estados)"
}

$estado = 'observado'
if ($inconcluso.Count -gt 0) { $estado = 'INCONCLUSO: ' + ($inconcluso -join '; ') }
$texto = New-Object 'System.Collections.Generic.List[string]'
$texto.Add("estado: $estado")
$texto.Add("calculado: $(Hora)")
$texto.Add("inicio de la corrida: $(Hora-De-Ns $inicioNs)")
$texto.Add("cierre: $cierre, secuencia objetivo $objetivo")
$texto.Add("tolerancia relativa del valor: $(Texto-Real $Tolerancia)")
$texto.Add("mapeos: $((Resolve-Path -LiteralPath $Mapeos).Path)")
foreach ($f in @($resultado | ForEach-Object { $_.fuente } | Sort-Object -Unique)) {
    $filas = @($resultado | Where-Object { $_.fuente -ceq $f })
    $ts = @($filas | ForEach-Object { [int64]$_.timestamp } | Sort-Object)
    $texto.Add((Linea-Resumen $f $filas) + ", timestamps de $(Hora-De-Ns $ts[0]) a $(Hora-De-Ns $ts[-1])")
}
$texto.Add((Linea-Resumen 'total' $resultado))
$texto.Add("procedencia: lecturas a la entrada del núcleo $lecturasNucleo; mensajes del broker $mensajes (más $testigos testigos de la captura, apartados)")
$texto.Add("fuera del denominador: no válidas $($esperado.no_validas.Count)")
$texto.Add("informativo: lecturas repetidas con el mismo valor $($esperado.repetidas); mensajes del broker sin lecturas $sinLecturas; campos que el adaptador MQTT rechazaría $rechazosLocales; mensajes no interpretados $($noInterpretados.Count)")
if ($hayBroker -and $hayLecturas) {
    $texto.Add("cruce MQTT: $(@($cruce | Where-Object { $_.visto_en -ceq 'solo broker' }).Count) solo en el broker, $(@($cruce | Where-Object { $_.visto_en -ceq 'solo entrada del núcleo' }).Count) solo a la entrada del núcleo")
}
$texto | Set-Content -LiteralPath $salidas['porcentaje.txt'] -Encoding UTF8
$texto
