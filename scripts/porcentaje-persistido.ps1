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
# Lo esperado de la fuente MQTT sale solo del broker: nunca de la entrada del
# núcleo, que es posterior al adaptador. Si faltan mqtt-broker.txt o su
# informe y hay lecturas MQTT a la entrada del núcleo, el script se detiene
# sin calcular (revisión de Codex del paso 1 de A12; en A11 el núcleo hacía de
# respaldo). Con -FuentesEsperadas, cada fuente nombrada tiene que tener su
# captura y sus identidades: si falta una, no se calcula ningún porcentaje,
# tampoco el total con la otra sola. Cada captura tiene que decir "completa: si".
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
    [int]$EsperaMaximaSegundos = 120,
    # Archivo de la carpeta escrito por guardar-cierre.ps1 (cierre-guardado.csv).
    [string]$CierreGuardado = '',
    # Fuentes que la corrida tiene que tener, separadas por coma (por ejemplo
    # modbus-01,mqtt-01, como las pasa corrida-corte.ps1). Vacío: las que haya.
    [string]$FuentesEsperadas = ''
)
. $PSScriptRoot\comun.ps1
# En PowerShell 5.1, $PSScriptRoot está vacío en los valores por defecto de
# param: el valor se completa acá.
if (-not $Mapeos) { $Mapeos = Join-Path $PSScriptRoot '..\config\mapeos' }
Comprobar-Carpeta $Carpeta
# Con el cierre guardado no hace falta NATS: solo se consulta InfluxDB.
if ($CierreGuardado) { Comprobar-Puertos $Proyecto 'influxdb' } else { Comprobar-Puertos $Proyecto }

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
# En una captura de red vale el estado efectivo (Estado-Captura, comun.ps1):
# si la decodificación quedó pendiente y después se hizo con
# decodificar-captura.ps1, el de decodificacion-<servicio>.txt.
function Exigir-Completa([string]$Info) {
    if ($Info.StartsWith('captura-')) { $v = Estado-Captura $Carpeta $Info } else { $v = Leer-Linea $Info 'completa' }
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
# Una captura del núcleo sin lecturas decodificadas (decodificación pendiente)
# no se puede tomar como "sin captura": el conjunto esperado quedaría solo con
# MQTT sin avisar.
if (-not $hayLecturas -and (Test-Path -LiteralPath (Join-Path $Carpeta 'captura-nucleo.txt'))) {
    throw 'Hay captura-nucleo.txt pero no lecturas-nucleo.csv: la decodificación está pendiente (decodificar-captura.ps1)'
}
$hayBroker = Test-Path -LiteralPath $rutaBroker
$hayInfoBroker = Test-Path -LiteralPath (Join-Path $Carpeta 'mqtt-broker-info.txt')
if ($hayInfoBroker -and -not $hayBroker) { throw 'Hay mqtt-broker-info.txt pero no mqtt-broker.txt: falta la captura del broker' }
if ($hayBroker -and -not $hayInfoBroker) { throw 'Hay mqtt-broker.txt pero no mqtt-broker-info.txt: sin el informe no se sabe si la captura está completa' }
if (-not $hayLecturas -and -not $hayBroker) { throw "No hay lecturas-nucleo.csv ni mqtt-broker.txt en $Carpeta" }
# Cada fuente esperada, con la captura de la que sale: MQTT del broker, las
# demás de la entrada del núcleo.
$fuentesPedidas = @($FuentesEsperadas -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
foreach ($f in $fuentesPedidas) {
    if ($f -ceq $FuenteMqtt -and -not $hayBroker) { throw "Falta la captura del broker (mqtt-broker.txt): sin ella no hay conjunto esperado de $f, y no se calcula ningún porcentaje" }
    if ($f -cne $FuenteMqtt -and -not $hayLecturas) { throw "Falta la captura del núcleo (lecturas-nucleo.csv): sin ella no hay conjunto esperado de $f, y no se calcula ningún porcentaje" }
}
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
        if ($l.fuente -ceq $FuenteMqtt) {
            if (-not $hayBroker) { throw "Hay lecturas de $FuenteMqtt a la entrada del núcleo y falta la captura del broker: MQTT no se toma de la entrada del núcleo" }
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

# Cierre (Observar-Cierre, comun.ps1). Con -CierreGuardado se usa el que
# guardó guardar-cierre.ps1 al terminar la corrida, con el ensayo todavía
# levantado: sirve para calcular después de una decodificación pendiente, con
# solo InfluxDB arrancada. Cada paso queda en cierre.csv.
if ($CierreGuardado) {
    $c = Leer-Cierre-Guardado (Join-Path $Carpeta $CierreGuardado)
    $filasCierre = @($c.filas)
    $filasCierre += [pscustomobject]@{ hora = Hora; paso = 'procedencia'; detalle = "cierre guardado en $CierreGuardado (observado a las $($c.observado)), no observado por este script" }
} else {
    $c = Observar-Cierre $Proyecto $EsperaMaximaSegundos
    $filasCierre = @($c.filas)
}
$filasCierre | Export-Csv -LiteralPath $salidas['cierre.csv'] -NoTypeInformation -Encoding UTF8
$cierre = $c.cierre
$objetivo = $c.objetivo
foreach ($m in $c.inconcluso) { $inconcluso.Add($m) }

$puntos = Consultar-Puntos $esperado
$resultado = @(Comparar-Identidades $esperado $puntos $Tolerancia $inicioNs)

# Recorridos con foreach y una sola pasada para los resúmenes: en PowerShell
# 5.1 cada Where-Object o ForEach-Object sobre 240.000 filas (el corte de 1 h
# de A12) cuesta segundos, y el resumen hacía una docena.
$filasEsperadas = New-Object 'System.Collections.Generic.List[object]'
foreach ($e in $esperado.identidades.Values) {
    $filasEsperadas.Add([pscustomobject]@{
        fuente = $e.fuente; activo = $e.activo; variable = $e.variable; unidad = $e.unidad
        timestamp = [string]$e.timestamp; valor_esperado = Texto-Real $e.valor_esperado
        origen = $e.origen; valor_lectura = Texto-Real $e.valor_lectura; procedencia = $e.procedencia
    })
}
$filasEsperadas | Export-Csv -LiteralPath $salidas['esperadas.csv'] -NoTypeInformation -Encoding UTF8
$resultado | Export-Csv -LiteralPath $salidas['persistido.csv'] -NoTypeInformation -Encoding UTF8
# Cuentas por fuente y estado, y primer y último timestamp por fuente.
$cuentas = Nuevo-Diccionario
$primero = Nuevo-Diccionario
$ultimo = Nuevo-Diccionario
$faltantes = New-Object 'System.Collections.Generic.List[object]'
foreach ($r in $resultado) {
    if ($r.estado -cne 'correcta') { $faltantes.Add($r) }
    # El total va con la clave "*", que no puede ser el nombre de una fuente.
    foreach ($k in @("$($r.fuente)|$($r.estado)", "$($r.fuente)|", "*|$($r.estado)", '*|')) {
        if ($cuentas.ContainsKey($k)) { $cuentas[$k] += 1 } else { $cuentas[$k] = 1 }
    }
    $ts = [int64]$r.timestamp
    if (-not $primero.ContainsKey($r.fuente) -or $ts -lt $primero[$r.fuente]) { $primero[$r.fuente] = $ts }
    if (-not $ultimo.ContainsKey($r.fuente) -or $ts -gt $ultimo[$r.fuente]) { $ultimo[$r.fuente] = $ts }
}
function Cuenta([string]$Clave) { if ($cuentas.ContainsKey($Clave)) { [int]$cuentas[$Clave] } else { 0 } }
if ($faltantes.Count -gt 0) { $faltantes | Export-Csv -LiteralPath $salidas['faltantes.csv'] -NoTypeInformation -Encoding UTF8 }
if ($esperado.no_validas.Count -gt 0) { $esperado.no_validas | Export-Csv -LiteralPath $salidas['no-validas.csv'] -NoTypeInformation -Encoding UTF8 }
if ($noInterpretados.Count -gt 0) {
    $noInterpretados | Export-Csv -LiteralPath $salidas['no-interpretados.csv'] -NoTypeInformation -Encoding UTF8
    $inconcluso.Add("$($noInterpretados.Count) mensajes del broker que el script no pudo interpretar")
}
$nConflictos = Cuenta '*|conflicto'
if ($nConflictos -gt 0) { $inconcluso.Add("$nConflictos identidades en conflicto (la misma identidad con dos valores)") }
$nAnteriores = Cuenta '*|anterior al inicio'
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

function Linea-Resumen([string]$Nombre, [string]$Clave) {
    $total = Cuenta "$Clave|"
    $correctas = Cuenta "$Clave|correcta"
    $porcentaje = 'sin denominador (no hay identidades esperadas)'
    if ($total -gt 0) { $porcentaje = ([Math]::Round(100.0 * $correctas / $total, 3)).ToString($Invariante) + ' %' }
    $estados = (@('falta', 'unidad distinta', 'valor distinto', 'conflicto', 'anterior al inicio') | ForEach-Object { "${_}: $(Cuenta "$Clave|$_")" }) -join ', '
    "${Nombre}: $correctas de $total identidades esperadas, $porcentaje ($estados)"
}

foreach ($f in $fuentesPedidas) { if (-not $primero.ContainsKey($f)) { $inconcluso.Add("la fuente esperada $f no tiene identidades esperadas") } }
$estado = 'observado'
if ($inconcluso.Count -gt 0) { $estado = 'INCONCLUSO: ' + ($inconcluso -join '; ') }
$texto = New-Object 'System.Collections.Generic.List[string]'
$texto.Add("estado: $estado")
$texto.Add("calculado: $(Hora)")
$texto.Add("inicio de la corrida: $(Hora-De-Ns $inicioNs)")
$texto.Add("cierre: $cierre, secuencia objetivo $objetivo")
$texto.Add("tolerancia relativa del valor: $(Texto-Real $Tolerancia)")
$texto.Add("mapeos: $((Resolve-Path -LiteralPath $Mapeos).Path)")
foreach ($f in @($primero.Keys | Sort-Object -Unique)) {
    $texto.Add((Linea-Resumen $f $f) + ", timestamps de $(Hora-De-Ns $primero[$f]) a $(Hora-De-Ns $ultimo[$f])")
}
$sinIdentidades = @($fuentesPedidas | Where-Object { -not $primero.ContainsKey($_) })
if ($sinIdentidades.Count -gt 0) { $texto.Add("total: sin calcular (sin identidades esperadas de $($sinIdentidades -join ', '))") }
else { $texto.Add((Linea-Resumen 'total' '*')) }
$texto.Add("procedencia: lecturas a la entrada del núcleo $lecturasNucleo; mensajes del broker $mensajes (más $testigos testigos de la captura, apartados)")
$texto.Add("fuera del denominador: no válidas $($esperado.no_validas.Count)")
$texto.Add("informativo: lecturas repetidas con el mismo valor $($esperado.repetidas); mensajes del broker sin lecturas $sinLecturas; campos que el adaptador MQTT rechazaría $rechazosLocales; mensajes no interpretados $($noInterpretados.Count)")
if ($hayBroker -and $hayLecturas) {
    $texto.Add("cruce MQTT: $(@($cruce | Where-Object { $_.visto_en -ceq 'solo broker' }).Count) solo en el broker, $(@($cruce | Where-Object { $_.visto_en -ceq 'solo entrada del núcleo' }).Count) solo a la entrada del núcleo")
}
$texto | Set-Content -LiteralPath $salidas['porcentaje.txt'] -Encoding UTF8
$texto
