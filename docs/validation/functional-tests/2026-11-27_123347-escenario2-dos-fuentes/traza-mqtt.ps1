# Traza de un payload MQTT conocido del escenario 2 de A11, del broker al punto
# en InfluxDB: mensaje en el broker (capturar-mqtt.ps1), lecturas que entran al
# núcleo (capturar-red.ps1), eventos en el bus (nats sub, con su Nats-Msg-Id) y
# puntos en InfluxDB, con el mapeo que leyó el núcleo. Se guarda junto a la
# evidencia porque es como se armó esta traza; usa los scripts del paso 1
# (scripts/, commit 2c47235). Sigue las reglas de la revisión de Codex del
# paso 2: encabezados que distinguen mayúsculas, la fuente del evento comparada
# con la de la lectura, nats sub con plazo máximo, la respuesta cruda de
# InfluxDB guardada y la publicación elegida por un valor único del payload.
#
#   .\traza-mqtt.ps1 -Carpeta <subcarpeta nueva>
param(
    [Parameter(Mandatory)] [string]$Carpeta,
    [string]$Mapeos = 'C:\Repos\Industrial-telemetry-data-pipeline\config\mapeos',
    [string]$Proyecto = 'ensayo-a11',
    [string]$Scripts = 'C:\Repos\Industrial-telemetry-data-pipeline\scripts'
)
. (Join-Path $Scripts 'comun.ps1')
Comprobar-Carpeta $Carpeta
Comprobar-Puertos $Proyecto
$natsBox = 'natsio/nats-box:0.20.1@sha256:dd57687c32199867bfc42823e935174f37754a4281de957d6717469948b5b18b'
$rutaEventos = Archivo $Carpeta 'eventos-bus.txt'
$rutaInflux = Archivo $Carpeta 'influx-respuesta.json'
$rutaResumen = Archivo $Carpeta 'resumen.txt'
$rutaMapeo = Archivo $Carpeta 'mapeo-aplicado.txt'

# El payload: valores que el simulador no produce (presión y temperatura con
# cuatro decimales) y un timestamp con dígitos debajo del milisegundo, que el
# simulador no usa. Por eso se lo puede elegir por su contenido.
$topic = 'planta/linea1/compresor-2'
$ns = [DateTimeOffset]::UtcNow.AddSeconds(5).ToUnixTimeMilliseconds() * 1000000 + 123457
$resto = [int64]0
$seg = [Math]::DivRem($ns, [int64]1000000000, [ref]$resto)
$tsTexto = [DateTimeOffset]::FromUnixTimeSeconds($seg).ToOffset([TimeSpan]::FromHours(-3)).ToString('yyyy-MM-ddTHH:mm:ss', $Invariante) + '.' + $resto.ToString('D9') + '-03:00'
$payload = '{"ts":"' + $tsTexto + '","presion_bar":1.2345,"temperatura_c":33.3333,"en_marcha":true}'
$crudos = @{ 'presion_bar' = 1.2345; 'temperatura_c' = 33.3333; 'en_marcha' = 1.0 }

# 1. Captura del broker y de la entrada del núcleo, y la espera de sus archivos de lista.
function Lanzar([string]$Script, [string[]]$Argumentos, [string]$Nombre) {
    $p = Start-Process powershell.exe -ArgumentList (@('-NoProfile', '-File', (Join-Path $Scripts $Script)) + $Argumentos) `
        -RedirectStandardOutput (Join-Path $Carpeta "salida-$Nombre.txt") -RedirectStandardError (Join-Path $Carpeta "errores-$Nombre.txt") -PassThru -WindowStyle Hidden
    [void]$p.Handle
    $p
}
$procesos = [ordered]@{
    'mqtt-broker-lista.txt' = (Lanzar 'capturar-mqtt.ps1' @('-Carpeta', $Carpeta, '-Proyecto', $Proyecto, '-DuracionSegundos', '40') 'capturar-mqtt')
    'captura-nucleo-lista.txt' = (Lanzar 'capturar-red.ps1' @('-Carpeta', $Carpeta, '-Proyecto', $Proyecto, '-Servicio', 'nucleo', '-DuracionSegundos', '40') 'capturar-red-nucleo')
}
foreach ($lista in $procesos.Keys) {
    $limite = (Get-Date).AddSeconds(90)
    while (-not (Test-Path -LiteralPath (Join-Path $Carpeta $lista))) {
        if ($procesos[$lista].HasExited) { throw "La captura de $lista terminó antes de quedar lista (código $($procesos[$lista].ExitCode))" }
        if ((Get-Date) -gt $limite) { throw "La captura de $lista no quedó lista en 90 s" }
        Start-Sleep -Milliseconds 200
    }
}

# 2. Eventos del bus: suscripción común a telemetria.mqtt-01, con plazo máximo
# de 30 s (timeout de busybox dentro del contenedor). La salida se escribe
# dentro del contenedor, en la carpeta de la traza, byte por byte. Si no llega
# a suscribirse en 20 s, el script termina con error.
$absoluta = (Resolve-Path -LiteralPath $Carpeta).Path
$contenedor = "a11-traza-nats-sub-$Proyecto"
Ejecutar-Nativo {
    docker run -d --name $contenedor --network "${Proyecto}_interna" -v "${absoluta}:/traza" --entrypoint sh $natsBox `
        -c 'timeout 30 nats -s nats://nats:4222 sub telemetria.mqtt-01 --count 5000 > /traza/eventos-bus.txt 2>&1'
} | Out-Null
Exigir-Exito 'docker run de nats sub'
try {
    $limite = (Get-Date).AddSeconds(20)
    while (-not ((Test-Path -LiteralPath $rutaEventos) -and (Get-Content -LiteralPath $rutaEventos -Raw -Encoding UTF8) -match 'Subscribing on')) {
        if ((Get-Date) -gt $limite) { throw 'nats sub no se suscribió en 20 s' }
        Start-Sleep -Milliseconds 200
    }

    # 3. La publicación, con la comprobación de puntos previos de publicar-mqtt.ps1.
    $publicado = & (Join-Path $Scripts 'publicar-mqtt.ps1') -Carpeta $Carpeta -Proyecto $Proyecto -Nombre 'traza-mqtt' -Topic $topic -Payload $payload

    $codigoSub = [int](docker wait $contenedor)
    Exigir-Exito 'docker wait de nats sub'
} finally {
    Ejecutar-Nativo { docker rm -f $contenedor } | Out-Null
}
foreach ($lista in $procesos.Keys) {
    $p = $procesos[$lista]
    if (-not $p.WaitForExit(120000)) { Stop-Process -Id $p.Id -Force; throw "La captura de $lista no terminó en 120 s y se detuvo por su PID ($($p.Id))" }
    if ($p.ExitCode -ne 0) { throw "La captura de $lista terminó con código $($p.ExitCode)" }
}
foreach ($info in 'mqtt-broker-info.txt', 'captura-nucleo.txt') {
    $completa = Get-Content -LiteralPath (Join-Path $Carpeta $info) -Encoding UTF8 | Where-Object { $_.StartsWith('completa: ') }
    if ($completa -cne 'completa: si') { throw "La captura de $info no está completa: $completa" }
}

# 4. El mensaje en el broker, elegido por su payload, que es único.
$broker = @([IO.File]::ReadAllLines((Join-Path $Carpeta 'mqtt-broker.txt'), [Text.Encoding]::UTF8) | Where-Object { $_.EndsWith(' ' + $topic + ' ' + $payload, [StringComparison]::Ordinal) })
if ($broker.Count -ne 1) { throw "Se esperaba un solo mensaje con el payload publicado en el broker y hay $($broker.Count)" }
$llegadaBroker = Ns-De-Epoca ($broker[0].Split(' ')[0])

# 5. El mapeo, las lecturas, los eventos (índice que distingue mayúsculas) y
# la respuesta cruda de InfluxDB.
$mapeo = Leer-Mapeo $Mapeos
$lineasMapeo = @(Get-Content -LiteralPath (Join-Path $Mapeos 'mqtt-01.yaml') -Encoding UTF8 | Where-Object { $_ -like "*`"$($topic):*" })
$lineasModbus = @(Get-Content -LiteralPath (Join-Path $Mapeos 'modbus-01.yaml') -Encoding UTF8 | Where-Object { $_ -like '*"holding:0"*' })
[IO.File]::WriteAllLines($rutaMapeo, [string[]](@("archivo: $(Join-Path $Mapeos 'mqtt-01.yaml')") + $lineasMapeo + @('', "para comparar la temperatura, $(Join-Path $Mapeos 'modbus-01.yaml'):") + $lineasModbus), (New-Object Text.UTF8Encoding($false)))

$lecturas = @(Import-Csv -LiteralPath (Join-Path $Carpeta 'lecturas-nucleo.csv') -Encoding UTF8 | Where-Object { $_.timestamp -ceq [string]$ns })
$eventos = [IO.File]::ReadAllLines($rutaEventos, [Text.Encoding]::UTF8)
$porId = New-Object 'System.Collections.Generic.Dictionary[string,string]'
for ($i = 0; $i -lt $eventos.Count - 2; $i++) {
    if ($eventos[$i] -cmatch '\ANats-Msg-Id: (?<id>\S+)\z') { $porId[$Matches.id] = $eventos[$i + 2] }
}

$consulta = "SELECT valor FROM telemetria WHERE fuente='mqtt-01' AND activo='compresor-2' AND time = $ns GROUP BY variable, unidad"
$respuesta = Invoke-WebRequest -UseBasicParsing ("$InfluxUrl/query?db=middleware&epoch=ns&q=" + [uri]::EscapeDataString($consulta))
$bytes = $respuesta.RawContentStream.ToArray()
[IO.File]::WriteAllBytes($rutaInflux, $bytes)
$series = @(([Text.Encoding]::UTF8.GetString($bytes) | ConvertFrom-Json).results[0].series)
$puntos = @{}
foreach ($s in $series) { if ($s) { foreach ($v in $s.values) { $puntos[$s.tags.variable] = [pscustomobject]@{ timestamp = [int64]$v[0]; valor = [double]$v[1]; unidad = $s.tags.unidad } } } }

# 6. Controles por campo del payload.
$controles = New-Object 'System.Collections.Generic.List[object]'
function Control([string]$Que, [bool]$Ok) { $controles.Add([pscustomobject]@{ que = $Que; ok = $Ok }) }
$texto = New-Object 'System.Collections.Generic.List[string]'
$texto.Add('traza de un payload MQTT conocido, escenario 2 (Modbus y MQTT)')
$texto.Add("calculada: $(Hora)")
$texto.Add('')
$texto.Add("1. publicación: $($publicado -join ' ')")
$texto.Add("   topic $topic, payload $payload")
$texto.Add("   timestamp del payload $tsTexto = $ns ns ($(Hora-De-Ns $ns))")
$texto.Add("2. mensaje en el broker, único con ese payload, recibido por el suscriptor a las $(Hora-De-Ns $llegadaBroker)")
Control 'el broker tiene un solo mensaje con el payload publicado' ($broker.Count -eq 1)
Control "nats sub terminó por el plazo o por la cuenta (código $codigoSub)" ($codigoSub -eq 0 -or $codigoSub -eq 124 -or $codigoSub -eq 143)
$n = 3
foreach ($campo in 'presion_bar', 'temperatura_c', 'en_marcha') {
    $origen = "$($topic):$campo"
    $e = $mapeo['mqtt-01'][$origen]
    $esperado = $crudos[$campo] * $e.factor + $e.desplazamiento
    $limiteTol = 1e-9 * [Math]::Max(1, [Math]::Abs($esperado))
    $l = @($lecturas | Where-Object { $_.fuente -ceq 'mqtt-01' -and $_.origen -ceq $origen })
    $id = "mqtt-01:$($e.activo):$($e.variable):$ns"
    $ev = $null
    if ($porId.ContainsKey($id)) { $ev = $porId[$id] | ConvertFrom-Json }
    $pt = $puntos[$e.variable]
    $texto.Add("$n. $campo")
    $texto.Add("   lectura que entra al núcleo: $(if ($l.Count -eq 1) { "fuente $($l[0].fuente), origen $($l[0].origen), valor $($l[0].valor), timestamp $($l[0].timestamp), capturada a las $($l[0].hora_captura)" } else { "$($l.Count) lecturas" })")
    $texto.Add("   mapeo: activo $($e.activo), variable $($e.variable), unidad $($e.unidad), factor $(Texto-Real $e.factor), desplazamiento $(Texto-Real $e.desplazamiento); valor esperado $(Texto-Real $esperado)")
    $texto.Add("   evento en el bus, Nats-Msg-Id $(if ($ev) { $id + ': ' + $porId[$id] } else { $id + ': no está' })")
    $texto.Add("   punto en InfluxDB: $(if ($pt) { "variable $($e.variable), unidad $($pt.unidad), valor $(Texto-Real $pt.valor), timestamp $($pt.timestamp)" } else { 'no está' })")
    Control "${campo}: una sola lectura a la entrada del núcleo, con el valor del payload" ($l.Count -eq 1 -and [Math]::Abs((Leer-Numero $l[0].valor 'lectura') - $crudos[$campo]) -le 1e-12)
    Control "${campo}: el evento está en el bus y su fuente es la de la lectura" ($null -ne $ev -and $l.Count -eq 1 -and $ev.fuente -ceq $l[0].fuente)
    Control "${campo}: el evento tiene el activo, la variable y la unidad del mapeo" ($null -ne $ev -and $ev.activo -ceq $e.activo -and $ev.variable -ceq $e.variable -and $ev.unidad -ceq $e.unidad)
    Control "${campo}: el evento tiene el valor esperado" ($null -ne $ev -and [Math]::Abs([double]$ev.valor - $esperado) -le $limiteTol)
    Control "${campo}: el timestamp no cambia entre el payload, la lectura, el evento y el punto" ($null -ne $ev -and $null -ne $pt -and $l.Count -eq 1 -and [int64]$l[0].timestamp -eq $ns -and [int64]$ev.timestamp -eq $ns -and $pt.timestamp -eq $ns)
    Control "${campo}: el punto tiene el valor y la unidad del evento" ($null -ne $ev -and $null -ne $pt -and [Math]::Abs($pt.valor - [double]$ev.valor) -le $limiteTol -and $pt.unidad -ceq $ev.unidad)
    $n += 1
}
$tempMqtt = $mapeo['mqtt-01']["$($topic):temperatura_c"]
$tempModbus = $mapeo['modbus-01']['holding:0']
$texto.Add("$n. temperatura de las dos fuentes: mqtt-01 $($tempMqtt.activo) -> $($tempMqtt.variable) en $($tempMqtt.unidad); modbus-01 $($tempModbus.activo) -> $($tempModbus.variable) en $($tempModbus.unidad)")
Control 'la temperatura MQTT usa el mismo nombre canónico y la misma unidad que la Modbus, con su propia fuente y activo' ($tempMqtt.variable -ceq $tempModbus.variable -and $tempMqtt.unidad -ceq $tempModbus.unidad -and $tempMqtt.activo -cne $tempModbus.activo)
$texto.Add('')
foreach ($c in $controles) { $estado = 'NO coincide'; if ($c.ok) { $estado = 'coincide' }; $texto.Add("${estado}: $($c.que)") }
[IO.File]::WriteAllLines($rutaResumen, [string[]]$texto, (New-Object Text.UTF8Encoding($false)))
$texto
if (@($controles | Where-Object { -not $_.ok }).Count -gt 0) { exit 1 }
