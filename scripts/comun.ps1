# Funciones comunes de los scripts de medición (A10, paso 4). Cada script las
# carga con ". $PSScriptRoot\comun.ps1". Sirven para las verificaciones de A10
# y para registrar las corridas de la Fase IV (A11 a A13).
#
# Regla de todos los scripts: si falta una observación (un comando de Docker
# falló, un dato no está), el resultado es "sin observación" o "inconcluso",
# nunca un cero ni un "cumple".

$ErrorActionPreference = 'Stop'
$InfluxUrl = 'http://127.0.0.1:8086'
$NatsMonitoreo = 'http://127.0.0.1:8222'

# Hora de la estación con milisegundos y zona horaria, para que las muestras de
# distintos archivos se puedan ordenar en una sola línea de tiempo.
function Hora {
    [DateTimeOffset]::Now.ToString('yyyy-MM-ddTHH:mm:ss.fffzzz')
}

# Consulta InfluxDB con epoch=ns: los timestamps vuelven como enteros de
# nanosegundos, sin pasar por fechas con redondeo.
function Q([string]$Consulta) {
    $r = Invoke-RestMethod ("$InfluxUrl/query?db=middleware&epoch=ns&q=" + [uri]::EscapeDataString($Consulta))
    if ($r.results[0].error) { throw "InfluxDB: $($r.results[0].error)" }
    $r.results[0].series
}

# Estado y configuración de los streams y sus consumidores, desde /jsz.
function Leer-Jsz {
    (Invoke-RestMethod "$NatsMonitoreo/jsz?streams=true&consumers=true&config=true").account_details[0].stream_detail
}

function Comprobar-Carpeta([string]$Carpeta) {
    if (-not (Test-Path -LiteralPath $Carpeta -PathType Container)) {
        throw "La carpeta $Carpeta no existe: crearla antes con nueva-corrida.ps1"
    }
}

# Devuelve la ruta de un archivo de la corrida. Si ya existe, se detiene en
# lugar de sobrescribirlo: una repetición usa otra carpeta. No cubre dos
# scripts lanzados a la vez que escriban el mismo archivo: cada archivo de
# salida tiene un solo escritor por corrida.
function Archivo([string]$Carpeta, [string]$Nombre) {
    $ruta = Join-Path $Carpeta $Nombre
    if (Test-Path -LiteralPath $ruta) {
        throw "El archivo $ruta ya existe y no se sobrescribe. Usar otra carpeta (nueva-corrida.ps1)."
    }
    $ruta
}

# Convierte la salida JSON de un comando (varias líneas) en objetos. En
# PowerShell 5.1, ConvertFrom-Json entrega un arreglo como un único objeto:
# acá se recorren sus elementos uno por uno.
function Desde-Json {
    param([Parameter(ValueFromPipeline)] $Linea)
    begin { $lineas = New-Object System.Collections.Generic.List[string] }
    process { $lineas.Add([string]$Linea) }
    end { foreach ($o in (($lineas -join "`n") | ConvertFrom-Json)) { $o } }
}

# Corre un comando nativo y devuelve su salida y su salida de errores como
# texto. Hace falta para docker logs: el log de los componentes sale por la
# salida de errores, y en PowerShell 5.1, con 2>&1 y ErrorActionPreference
# en Stop, cada una de esas líneas se vuelve un error que corta el script.
# La salida se lee en UTF-8, que es como escriben los componentes (sin eso,
# PowerShell 5.1 usa la página de códigos de la consola y rompe las tildes).
# Después de llamarla, $LASTEXITCODE tiene el código del comando.
function Ejecutar-Nativo([scriptblock]$Comando) {
    $previo = $ErrorActionPreference
    $codificacion = [Console]::OutputEncoding
    $ErrorActionPreference = 'Continue'
    [Console]::OutputEncoding = [Text.Encoding]::UTF8
    try { & $Comando 2>&1 | ForEach-Object { "$_" } }
    finally { $ErrorActionPreference = $previo; [Console]::OutputEncoding = $codificacion }
}

# Corta el script si el último comando nativo falló.
function Exigir-Exito([string]$Que) {
    if ($LASTEXITCODE -ne 0) { throw "$Que falló (código $LASTEXITCODE)" }
}

# Contenedores del proyecto Compose, identificados por su etiqueta de proyecto,
# así no se confunden con los de otro proyecto que use los mismos servicios.
function Contenedores([string]$Proyecto) {
    $ids = @(docker ps -a --filter "label=com.docker.compose.project=$Proyecto" --format '{{.ID}}')
    Exigir-Exito 'docker ps'
    if ($ids.Count -eq 0 -or -not $ids[0]) { throw "No hay contenedores del proyecto $Proyecto" }
    docker inspect $ids | Desde-Json
    Exigir-Exito 'docker inspect'
}

function Contenedor([string]$Proyecto, [string]$Servicio) {
    $c = Contenedores $Proyecto | Where-Object { $_.Config.Labels.'com.docker.compose.service' -eq $Servicio }
    if (-not $c) { throw "El proyecto $Proyecto no tiene el servicio $Servicio" }
    $c
}

# /jsz (8222) y /ping (8086) se consultan en puertos fijos de la estación.
# Antes de registrar datos se comprueba que esos puertos los publica el
# contenedor del proyecto elegido y no otro (por ejemplo, el entorno principal
# levantado a la vez que un ensayo). InfluxDB puede estar detenida (durante un
# corte): entonces se exige que nadie más publique 8086.
function Comprobar-Puertos([string]$Proyecto, [string[]]$Servicios = @('nats', 'influxdb')) {
    $puertos = @{ 'nats' = 8222; 'influxdb' = 8086 }
    foreach ($p in @($Servicios | ForEach-Object { , @($_, $puertos[$_]) })) {
        $c = Contenedor $Proyecto $p[0]
        $enlace = $c.HostConfig.PortBindings."$($p[1])/tcp"
        if (-not $enlace -or $enlace[0].HostPort -ne "$($p[1])") {
            throw "El servicio $($p[0]) del proyecto $Proyecto no publica el puerto $($p[1])"
        }
        $publican = @(docker ps --filter "publish=$($p[1])" --format '{{.ID}}' | Where-Object { $_ })
        Exigir-Exito 'docker ps'
        $ajenos = @($publican | Where-Object { -not $c.Id.StartsWith($_) })
        if ($ajenos.Count -gt 0) { throw "El puerto $($p[1]) lo publica otro contenedor ($($ajenos -join ', ')), no $($p[0]) de $Proyecto" }
        if ($c.State.Running -and $publican.Count -eq 0) { throw "El puerto $($p[1]) no aparece publicado por $($p[0]) de $Proyecto" }
    }
}

# Agrega una observación de los dos streams y de sus consumidores a
# streams.csv y consumidores.csv. Es la observación externa a InfluxDB.
function Observar-Streams([string]$RutaStreams, [string]$RutaConsumidores) {
    $hora = Hora
    foreach ($s in Leer-Jsz) {
        [pscustomobject]@{
            hora = $hora; stream = $s.name; mensajes = $s.state.messages; bytes = $s.state.bytes
            max_bytes = $s.config.max_bytes; primera_secuencia = $s.state.first_seq; ultima_secuencia = $s.state.last_seq
        } | Export-Csv -LiteralPath $RutaStreams -Append -NoTypeInformation -Encoding UTF8
        foreach ($c in $s.consumer_detail) {
            [pscustomobject]@{
                hora = $hora; stream = $s.name; consumidor = $c.name; pendientes = $c.num_pending
                sin_confirmar = $c.num_ack_pending; reentregados = $c.num_redelivered
                piso_confirmacion_stream = $c.ack_floor.stream_seq
            } | Export-Csv -LiteralPath $RutaConsumidores -Append -NoTypeInformation -Encoding UTF8
        }
    }
}

# Regla de capacidad (A4, 4.6; A10): ocupación inicial + margen x crecimiento
# proyectado <= capacidad. La capacidad libre al final del corte proyectado es
# 100 x (capacidad - ocupación inicial - crecimiento) / capacidad, y la
# demanda es la ocupación inicial más el crecimiento.
function Calcular-Capacidad([double]$Inicial, [double]$BytesPorSegundo, [double]$Horas, [double]$Margen, [double]$Capacidad) {
    $crecimiento = $BytesPorSegundo * 3600 * $Horas
    $necesario = $Inicial + $Margen * $crecimiento
    [pscustomobject]@{
        crecimiento = $crecimiento
        necesario = $necesario
        cumple = ($necesario -le $Capacidad)
        libre_pct = 100 * ($Capacidad - $Inicial - $crecimiento) / $Capacidad
        sobre_la_demanda_pct = 100 * ($Capacidad / ($Inicial + $crecimiento) - 1)
    }
}

# Rechazos por stream lleno del núcleo dentro de una ventana [Desde, Hasta].
# Hace falta una lectura del contador anterior o igual a Desde y otra
# posterior o igual a Hasta, las dos del mismo arranque del núcleo (el
# contador vuelve a cero al reiniciarse). Si falta alguna, la ventana queda
# inconclusa. Si el intervalo entre las dos lecturas es más amplio que la
# ventana y hubo un incremento, no se sabe en qué tramo ocurrió.
# Lecturas: objetos con hora (DateTimeOffset) y valor (entero).
function Evaluar-Rechazos($Lecturas, [DateTimeOffset]$Desde, [DateTimeOffset]$Hasta, [string]$ArranqueAntes, [string]$ArranqueDespues) {
    $l = @($Lecturas | Sort-Object { $_.hora })
    $antes = $l | Where-Object { $_.hora -le $Desde } | Select-Object -Last 1
    $despues = $l | Where-Object { $_.hora -ge $Hasta } | Select-Object -First 1
    $r = [pscustomobject]@{ estado = 'inconcluso'; rechazos = $null; antes = $antes; despues = $despues; nota = '' }
    if ($ArranqueAntes -ne $ArranqueDespues) { $r.nota = 'el núcleo se reinició durante la ventana'; return $r }
    if (-not $antes) { $r.nota = 'no hay lectura del contador anterior o igual al inicio de la ventana'; return $r }
    if (-not $despues) { $r.nota = 'no hay lectura del contador posterior o igual al final de la ventana'; return $r }
    $arranque = [DateTimeOffset]::Parse(($ArranqueAntes -replace '(\.\d{7})\d*Z$', '$1Z'), [Globalization.CultureInfo]::InvariantCulture)
    if ($antes.hora -lt $arranque) { $r.nota = 'la lectura anterior es de otro arranque del núcleo'; return $r }
    $r.estado = 'observado'
    $r.rechazos = $despues.valor - $antes.valor
    if ($r.rechazos -gt 0 -and ($antes.hora -lt $Desde -or $despues.hora -gt $Hasta)) {
        $r.nota = "hubo $($r.rechazos) rechazos entre $($antes.hora.ToString('o')) y $($despues.hora.ToString('o')), un intervalo más amplio que la ventana: no se sabe en qué tramo ocurrieron"
    }
    $r
}

# ---------------------------------------------------------------------------
# A11: pruebas funcionales e integración (docs/validation/functional-tests).
# Las identidades, los mapeos y los diccionarios distinguen mayúsculas, como
# Go: los hashtables de PowerShell no, y un topic MQTT sí las distingue.
# Las expresiones regulares cierran con \z y no con $: en .NET, $ también
# acepta un salto de línea al final, y Go no.

$Invariante = [Globalization.CultureInfo]::InvariantCulture

# Topic del mensaje testigo con que capturar-mqtt.ps1 comprueba que la
# suscripción ya recibe. Está bajo planta/linea1/ para que lo cubra el filtro
# de la captura, y el adaptador no lo recibe porque se suscribe a una lista
# explícita de topics (config/adaptadores/mqtt-01.yaml).
$TopicTestigo = 'planta/linea1/testigo-captura-a11'

function Nuevo-Diccionario { New-Object 'System.Collections.Generic.Dictionary[string,object]' }

# Texto de un real que se vuelve a leer igual. [string] de PowerShell 5.1
# redondea a 15 cifras.
function Texto-Real([double]$Valor) { $Valor.ToString('R', $Invariante) }

# Hora de la estación de un instante en nanosegundos Unix, con el mismo
# formato que Hora.
function Hora-De-Ns([int64]$Ns) {
    $resto = [int64]0
    $ms = [Math]::DivRem($Ns, [int64]1000000, [ref]$resto)
    if ($resto -lt 0) { $ms -= 1 }
    [DateTimeOffset]::FromUnixTimeMilliseconds($ms).ToLocalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffzzz')
}

# Nanosegundos Unix de un instante escrito como segundos y fracción
# (frame.time_epoch de tshark, %U de mosquitto_sub), sin pasar por reales.
function Ns-De-Epoca([string]$Texto) {
    $m = [regex]::Match($Texto, '\A(?<s>\d+)\.(?<f>\d{1,9})\z')
    if (-not $m.Success) { throw "Instante con una forma no esperada: '$Texto'" }
    [int64]$m.Groups['s'].Value * 1000000000 + [int64]$m.Groups['f'].Value.PadRight(9, '0')
}

# Nanosegundos Unix de una hora escrita con Hora (o con ToString('o')).
function Ns-De-Hora([string]$Texto) {
    $d = [DateTimeOffset]::Parse($Texto, $Invariante)
    ($d.UtcTicks - 621355968000000000) * 100
}

# Lee un número de un mapeo o de una captura. Lo que no es un número finito en
# notación decimal (hexadecimal, NaN, infinito) corta el script.
function Leer-Numero([string]$Texto, [string]$Donde) {
    $n = 0.0
    $ok = [double]::TryParse($Texto, [Globalization.NumberStyles]::Float, $Invariante, [ref]$n)
    if (-not $ok -or [double]::IsNaN($n) -or [double]::IsInfinity($n)) { throw "${Donde}: '$Texto' no es un número finito" }
    $n
}

# Lee los mapeos del núcleo (A5, 5.4) para calcular el conjunto esperado sin
# pasar por el núcleo. PowerShell 5.1 no trae lector de YAML, así que se lee
# línea por línea la forma que tienen los archivos del repositorio: comentarios,
# líneas en blanco, "fuente: nombre", "entradas:" y una entrada por línea entre
# llaves. Cualquier otra línea corta el script, porque una línea que no se
# entiende cambiaría el conjunto esperado sin aviso. No repite las validaciones
# del núcleo (factor distinto de cero, unicidad entre archivos, una unidad por
# variable): con un mapeo inválido el núcleo no arranca, y acá se leen los
# mapeos con que arrancó. Devuelve un diccionario fuente -> origen -> entrada.
function Leer-Mapeo([string]$Carpeta) {
    $archivos = @(Get-ChildItem -LiteralPath $Carpeta -Filter '*.yaml' -File | Sort-Object Name)
    if ($archivos.Count -eq 0) { throw "No hay archivos de mapeo (*.yaml) en $Carpeta" }
    # Un valor es texto entre comillas dobles sin barras (sin secuencias de
    # escape) o una palabra sin comillas, espacios, comas ni llaves. Solo se
    # admiten espacios como separación: YAML no admite tabulaciones como
    # sangría, y una línea así no es la forma de los archivos del repositorio.
    $patron = '\A *- +\{origen: *"(?<origen>[^"\\]+)",' +
        ' *activo: *(?:"(?<activo>[^"\\]+)"|(?<activo>[^"''\s,{}]+)),' +
        ' *variable: *(?:"(?<variable>[^"\\]+)"|(?<variable>[^"''\s,{}]+)),' +
        ' *unidad: *(?:"(?<unidad>[^"\\]+)"|(?<unidad>[^"''\s,{}]+)),' +
        ' *factor: *(?<factor>[^"''\s,{}]+),' +
        ' *desplazamiento: *(?<desplazamiento>[^"''\s,{}]+)\} *\z'
    $mapeo = Nuevo-Diccionario
    foreach ($a in $archivos) {
        $lineas = [IO.File]::ReadAllLines($a.FullName, [Text.Encoding]::UTF8)
        $fuente = $null
        $enEntradas = $false
        $entradas = Nuevo-Diccionario
        for ($i = 0; $i -lt $lineas.Count; $i++) {
            $l = $lineas[$i]
            $donde = "$($a.Name), línea $($i + 1)"
            if ($l -cmatch '\A *(#.*)?\z') { continue }
            if ($l -cmatch '\Afuente: *(?<f>[a-z0-9_-]+) *\z') {
                if ($fuente) { throw "${donde}: la fuente aparece dos veces" }
                $fuente = $Matches.f
                continue
            }
            if ($l -cmatch '\Aentradas: *\z') {
                if (-not $fuente) { throw "${donde}: 'entradas:' antes de la fuente" }
                if ($enEntradas) { throw "${donde}: 'entradas:' aparece dos veces" }
                $enEntradas = $true
                continue
            }
            $m = [regex]::Match($l, $patron)
            if (-not $m.Success) { throw "${donde}: formato no esperado: $l" }
            if (-not $enEntradas) { throw "${donde}: entrada antes de 'entradas:'" }
            $origen = $m.Groups['origen'].Value
            if ($entradas.ContainsKey($origen)) { throw "${donde}: el origen $origen aparece dos veces" }
            # Un entero con cero inicial (010) puede leerse como octal en YAML:
            # se rechaza en lugar de adivinar qué valor tomó el núcleo.
            foreach ($campo in 'factor', 'desplazamiento') {
                if ($m.Groups[$campo].Value -cmatch '\A[-+]?0[0-9]') { throw "${donde}, ${campo}: '$($m.Groups[$campo].Value)' tiene un cero inicial (YAML lo puede leer como octal)" }
            }
            $entradas[$origen] = [pscustomobject]@{
                activo = $m.Groups['activo'].Value
                variable = $m.Groups['variable'].Value
                unidad = $m.Groups['unidad'].Value
                factor = Leer-Numero $m.Groups['factor'].Value "$donde, factor"
                desplazamiento = Leer-Numero $m.Groups['desplazamiento'].Value "$donde, desplazamiento"
            }
        }
        if (-not $fuente) { throw "$($a.Name): no tiene 'fuente:'" }
        if ($entradas.Count -eq 0) { throw "$($a.Name): no tiene entradas" }
        if ($mapeo.ContainsKey($fuente)) { throw "$($a.Name): la fuente $fuente ya está en otro archivo" }
        $mapeo[$fuente] = $entradas
    }
    $mapeo
}

# Timestamp RFC 3339 a nanosegundos Unix, con la misma forma que admite el
# adaptador MQTT (cmd/adaptador-mqtt/payload.go, formaRFC3339): punto decimal,
# hasta nueve decimales y zona Z o +-hh:mm. Devuelve $null si el adaptador lo
# rechazaría. La cuenta se hace con enteros, sin pasar por fechas con ticks de
# 100 ns ni por reales.
function Rfc3339-A-Ns([string]$Texto) {
    $m = [regex]::Match($Texto, '\A(?<a>\d{4})-(?<mes>\d{2})-(?<d>\d{2})T(?<h>\d{2}):(?<mi>\d{2}):(?<s>\d{2})(?:\.(?<f>\d{1,9}))?(?:(?<z>Z)|(?<signo>[+-])(?<zh>[01]\d|2[0-3]):(?<zm>[0-5]\d))\z')
    if (-not $m.Success) { return $null }
    try {
        $utc = New-Object DateTime ([int]$m.Groups['a'].Value), ([int]$m.Groups['mes'].Value), ([int]$m.Groups['d'].Value),
            ([int]$m.Groups['h'].Value), ([int]$m.Groups['mi'].Value), ([int]$m.Groups['s'].Value), ([DateTimeKind]::Utc)
    } catch {
        return $null  # fecha u hora inexistente (30 de febrero, hora 24)
    }
    $epoca = New-Object DateTime 1970, 1, 1, 0, 0, 0, ([DateTimeKind]::Utc)
    $resto = [int64]0
    $segundos = [Math]::DivRem([int64]($utc - $epoca).Ticks, [int64]10000000, [ref]$resto)
    if (-not $m.Groups['z'].Success) {
        $desfase = [int64]$m.Groups['zh'].Value * 3600 + [int64]$m.Groups['zm'].Value * 60
        if ($m.Groups['signo'].Value -eq '+') { $segundos -= $desfase } else { $segundos += $desfase }
    }
    $fraccion = [int64]0
    if ($m.Groups['f'].Success) { $fraccion = [int64]$m.Groups['f'].Value.PadRight(9, '0') }
    $ns = [decimal]$segundos * 1000000000 + $fraccion
    if ($ns -gt [int64]::MaxValue -or $ns -lt [int64]::MinValue) { return $null }
    [int64]$ns
}

# Consulta InfluxDB como Q, pero decodifica la respuesta en UTF-8:
# Invoke-RestMethod de PowerShell 5.1 la lee como Latin-1 (InfluxDB no declara
# el juego de caracteres) y °C llega como Â°C, lo que impide comparar unidades.
# Corta el script si InfluxDB devolvió un resultado parcial.
function Consultar-Influx([string]$Consulta) {
    $r = Invoke-WebRequest -UseBasicParsing ("$InfluxUrl/query?db=middleware&epoch=ns&q=" + [uri]::EscapeDataString($Consulta))
    $j = [Text.Encoding]::UTF8.GetString($r.RawContentStream.ToArray()) | ConvertFrom-Json
    $res = $j.results[0]
    if ($res.error) { throw "InfluxDB: $($res.error)" }
    if ($res.partial -or @($res.series | Where-Object { $_.partial }).Count -gt 0) { throw "InfluxDB devolvió un resultado parcial para: $Consulta" }
    $res.series
}

# Imagen de captura (scripts/captura/Dockerfile): tcpdump captura y tshark
# decodifica. El nombre lleva las dos versiones: si se cambia una en el
# Dockerfile, se cambia también acá.
$ImagenCaptura = 'a11-captura:tcpdump-4.99.6-r1-tshark-4.6.9-r0'

function Preparar-Captura {
    $id = docker image ls -q $ImagenCaptura
    Exigir-Exito 'docker image ls'
    if (-not $id) {
        Ejecutar-Nativo { docker build -t $ImagenCaptura (Join-Path $PSScriptRoot 'captura') } | Out-Null
        Exigir-Exito 'docker build de la imagen de captura'
    }
    $ImagenCaptura
}

# Corre tshark sobre un pcap de una carpeta y devuelve sus filas (un campo por
# columna, separados por tabulación). -2 hace dos pasadas, para que cada
# segmento sepa en qué trama se rearmó (tcp.reassembled_in). Cualquier línea
# que no sea una fila (un aviso de tshark, por ejemplo un archivo cortado)
# corta el script, salvo el aviso de que corre como root.
function Correr-Tshark([string]$RutaPcap, [string[]]$Opciones, [string[]]$Campos) {
    $imagen = Preparar-Captura
    $carpeta = (Resolve-Path -LiteralPath (Split-Path -Parent $RutaPcap)).Path
    $archivo = Split-Path -Leaf $RutaPcap
    $extra = @()
    foreach ($c in $Campos) { $extra += '-e'; $extra += $c }
    $salida = @(Ejecutar-Nativo {
        docker run --rm -v "${carpeta}:/captura:ro" --entrypoint tshark $imagen -2 -n -r "/captura/$archivo" @Opciones `
            -T fields -E separator=/t -E occurrence=a -E 'aggregator=,' @extra
    })
    if ($LASTEXITCODE -ne 0) { throw "tshark falló (código $LASTEXITCODE): $($salida -join ' | ')" }
    $filas = New-Object 'System.Collections.Generic.List[object]'
    foreach ($l in $salida) {
        if ($l -cmatch '\A\d+\t') {
            $v = $l.Split("`t")
            if ($v.Count -ne $Campos.Count) { throw "tshark devolvió $($v.Count) campos y se pidieron $($Campos.Count): $l" }
            $o = [ordered]@{}
            for ($i = 0; $i -lt $Campos.Count; $i++) { $o[$Campos[$i]] = $v[$i] }
            $filas.Add([pscustomobject]$o)
        } elseif ($l -cnotmatch '\ARunning as user "root"' -and $l.Trim()) {
            throw "Aviso de tshark: $l"
        }
    }
    $filas
}

function Bytes-De-Hex([string]$Hex) {
    if ($Hex.Length % 2 -ne 0 -or $Hex -cnotmatch '\A[0-9a-f]*\z') { throw "Texto hexadecimal no válido: $Hex" }
    $b = New-Object byte[] ($Hex.Length / 2)
    for ($i = 0; $i -lt $b.Length; $i++) { $b[$i] = [Convert]::ToByte($Hex.Substring(2 * $i, 2), 16) }
    $b
}

# Lecturas que entran al núcleo por POST /lecturas (A4, 4.4), decodificadas
# con el analizador HTTP de tshark, que rearma cada petición aunque llegue en
# varios segmentos TCP. Cada cuerpo tiene que ser exactamente una lectura con
# la forma que produce Go para internal/lectura. Va a problemas todo lo que
# impide afirmar que se vio cada lectura completa: un segmento previo no
# capturado, datos que no forman una petición completa (por ejemplo, una
# petición que la captura tomó por la mitad), otro método o ruta, y un cuerpo
# que no es una lectura.
function Lecturas-De-Pcap([string]$RutaPcap, [int]$Puerto = 8080) {
    $campos = @('frame.number', 'frame.time_epoch', 'tcp.stream', 'tcp.len', 'tcp.analysis.lost_segment', 'tcp.reassembled_in',
        'http.request', 'http.request.method', 'http.request.uri', 'http.file_data')
    $filas = Correr-Tshark $RutaPcap @('-d', "tcp.port==$Puerto,http") $campos
    $patron = '\A\{"fuente":"(?<fuente>[^"\\]*)","origen":"(?<origen>[^"\\]*)","valor":(?<valor>-?\d+(?:\.\d+)?(?:[eE][-+]?\d+)?),"timestamp":(?<ts>-?\d+)\}\z'
    $lecturas = New-Object 'System.Collections.Generic.List[object]'
    $problemas = New-Object 'System.Collections.Generic.List[object]'
    foreach ($f in $filas) {
        $ns = Ns-De-Epoca $f.'frame.time_epoch'
        $base = [ordered]@{ captura_ns = [string]$ns; hora_captura = Hora-De-Ns $ns; trama = $f.'frame.number'; conexion = $f.'tcp.stream' }
        if ($f.'tcp.analysis.lost_segment') { $problemas.Add([pscustomobject]($base + @{ motivo = 'segmento previo no capturado' })) }
        if (-not $f.'http.request') {
            if ([int]$f.'tcp.len' -gt 0 -and -not $f.'tcp.reassembled_in') {
                $problemas.Add([pscustomobject]($base + @{ motivo = 'datos que no forman una petición HTTP completa' }))
            }
            continue
        }
        $metodos = $f.'http.request.method'.Split(',')
        $rutas = $f.'http.request.uri'.Split(',')
        $cuerpos = $f.'http.file_data'.Split(',')
        if ($metodos.Count -ne $rutas.Count -or $metodos.Count -ne $cuerpos.Count) {
            $problemas.Add([pscustomobject]($base + @{ motivo = 'peticiones con un cuerpo de menos o de más' }))
            continue
        }
        for ($k = 0; $k -lt $metodos.Count; $k++) {
            if ($metodos[$k] -cne 'POST' -or $rutas[$k] -cne '/lecturas') {
                $problemas.Add([pscustomobject]($base + @{ motivo = "petición $($metodos[$k]) $($rutas[$k])" }))
                continue
            }
            $texto = [Text.Encoding]::UTF8.GetString((Bytes-De-Hex $cuerpos[$k]))
            $m = [regex]::Match($texto, $patron)
            if (-not $m.Success) {
                $problemas.Add([pscustomobject]($base + @{ motivo = "cuerpo que no es una lectura: $texto" }))
                continue
            }
            $lecturas.Add([pscustomobject]($base + [ordered]@{
                fuente = $m.Groups['fuente'].Value; origen = $m.Groups['origen'].Value
                valor = $m.Groups['valor'].Value; timestamp = $m.Groups['ts'].Value
            }))
        }
    }
    [pscustomobject]@{ lecturas = $lecturas; problemas = $problemas; tramas = $filas.Count }
}

# Registros de las respuestas Modbus TCP vistas en el simulador, decodificados
# con el analizador Modbus de tshark. tshark une cada respuesta con su pedido
# dentro de la misma conexión TCP (modbus.request_frame), así que dos
# conexiones con el mismo número de transacción no se cruzan, y da la
# dirección de cada registro a partir del pedido. Va a problemas lo que no se
# puede interpretar: un segmento previo no capturado, datos que no son
# Modbus/TCP, varias tramas en un segmento, una excepción o una respuesta sin
# pedido. Hace falta indicarle el puerto con mbtcp.tcp.port: con -d solo
# decodifica, pero no distingue pedido de respuesta.
function Registros-Modbus-De-Pcap([string]$RutaPcap, [int]$Puerto = 5020) {
    $campos = @('frame.number', 'frame.time_epoch', 'tcp.stream', 'tcp.srcport', 'tcp.len', 'tcp.analysis.lost_segment', 'tcp.reassembled_in',
        'mbtcp.trans_id', 'modbus.func_code', 'modbus.request_frame', 'modbus.regnum16', 'modbus.regval_uint16', 'modbus.exception_code')
    $filas = Correr-Tshark $RutaPcap @('-o', "mbtcp.tcp.port:$Puerto") $campos
    $registros = New-Object 'System.Collections.Generic.List[object]'
    $problemas = New-Object 'System.Collections.Generic.List[object]'
    $pedidos = New-Object 'System.Collections.Generic.HashSet[string]'
    $respondidos = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($f in $filas) {
        $ns = Ns-De-Epoca $f.'frame.time_epoch'
        $base = [ordered]@{ captura_ns = [string]$ns; hora_captura = Hora-De-Ns $ns; trama = $f.'frame.number'; conexion = $f.'tcp.stream' }
        if ($f.'tcp.analysis.lost_segment') { $problemas.Add([pscustomobject]($base + @{ motivo = 'segmento previo no capturado' })) }
        $tid = $f.'mbtcp.trans_id'
        if (-not $tid) {
            if ([int]$f.'tcp.len' -gt 0 -and -not $f.'tcp.reassembled_in') { $problemas.Add([pscustomobject]($base + @{ motivo = 'datos que no son Modbus/TCP' })) }
            continue
        }
        if ($tid.Contains(',')) { $problemas.Add([pscustomobject]($base + @{ motivo = "varias tramas Modbus en un segmento ($tid)" })); continue }
        if ([int]$f.'tcp.srcport' -ne $Puerto) { [void]$pedidos.Add($f.'frame.number'); continue }
        if ($f.'modbus.exception_code') { $problemas.Add([pscustomobject]($base + @{ motivo = "excepción Modbus $($f.'modbus.exception_code') (transacción $tid)" })); continue }
        if (-not $f.'modbus.request_frame') { $problemas.Add([pscustomobject]($base + @{ motivo = "respuesta sin pedido (transacción $tid)" })); continue }
        $numeros = @($f.'modbus.regnum16'.Split(',') | Where-Object { $_ })
        $valores = @($f.'modbus.regval_uint16'.Split(',') | Where-Object { $_ })
        if ($numeros.Count -eq 0 -or $numeros.Count -ne $valores.Count) { $problemas.Add([pscustomobject]($base + @{ motivo = "respuesta sin registros legibles (transacción $tid)" })); continue }
        [void]$respondidos.Add($f.'modbus.request_frame')
        for ($k = 0; $k -lt $numeros.Count; $k++) {
            $registros.Add([pscustomobject]($base + [ordered]@{
                transaccion = $tid; trama_pedido = $f.'modbus.request_frame'; direccion = $numeros[$k]; valor = $valores[$k]
            }))
        }
    }
    $sinRespuesta = @($pedidos | Where-Object { -not $respondidos.Contains($_) }).Count
    [pscustomobject]@{ registros = $registros; problemas = $problemas; pedidos_sin_respuesta = $sinRespuesta; tramas = $filas.Count }
}

# Lecturas que el adaptador MQTT saca de un payload, con sus mismas reglas
# (cmd/adaptador-mqtt/payload.go): una por cada campo numérico o booleano,
# salvo el del timestamp, y ninguna si el timestamp no es RFC 3339 válido.
# El número se lee del texto del payload, no del valor que arma
# ConvertFrom-Json, que en PowerShell 5.1 pasa los decimales a [decimal].
#
# Si el script no puede leer el payload (ConvertFrom-Json falla, por ejemplo
# con dos claves que solo difieren en mayúsculas, que Go sí acepta), el
# resultado dice interpretado = $false: no se sabe qué lecturas armó el
# adaptador, y quien lo usa tiene que dejar el resultado INCONCLUSO en lugar
# de achicar el conjunto esperado.
function Lecturas-De-Payload([string]$Topic, [string]$Payload, [string]$CampoTimestamp) {
    $r = [pscustomobject]@{ lecturas = New-Object 'System.Collections.Generic.List[object]'; rechazos = 0; motivo = ''; interpretado = $true }
    try { $o = $Payload | ConvertFrom-Json } catch {
        $r.interpretado = $false
        $r.motivo = "el script no pudo leer el JSON: $($_.Exception.Message)"
        return $r
    }
    if ($o -isnot [Management.Automation.PSCustomObject]) { $r.motivo = 'no es un objeto'; return $r }
    $campos = @($o.PSObject.Properties | Where-Object { $_.Name -cne $CampoTimestamp })
    $ts = @($o.PSObject.Properties | Where-Object { $_.Name -ceq $CampoTimestamp })
    $ns = $null
    if ($ts.Count -eq 1 -and $ts[0].Value -is [string]) { $ns = Rfc3339-A-Ns $ts[0].Value }
    if ($null -eq $ns) { $r.rechazos = $campos.Count; $r.motivo = 'timestamp ausente o inválido'; return $r }
    foreach ($c in $campos) {
        $valor = $null
        if ($c.Value -is [bool]) { $valor = [double][int]$c.Value }
        elseif ($c.Value -is [int] -or $c.Value -is [long] -or $c.Value -is [decimal] -or $c.Value -is [double]) {
            $texto = [regex]::Matches($Payload, '"' + [regex]::Escape($c.Name) + '"\s*:\s*(?<v>-?\d+(?:\.\d+)?(?:[eE][-+]?\d+)?)\s*(?=[,}])')
            if ($texto.Count -ne 1) {
                $r.interpretado = $false
                $r.motivo = "no se pudo leer el texto del número de '$($c.Name)'"
                $r.lecturas.Clear()
                return $r
            }
            $n = 0.0
            if ([double]::TryParse($texto[0].Groups['v'].Value, [Globalization.NumberStyles]::Float, $Invariante, [ref]$n) -and -not [double]::IsInfinity($n)) { $valor = $n }
        }
        if ($null -eq $valor) { $r.rechazos += 1; continue }
        $r.lecturas.Add([pscustomobject]@{ origen = "${Topic}:$($c.Name)"; valor = $valor; timestamp = $ns })
    }
    $r
}

# Conjunto esperado de identidades (A5, 5.3): fuente, activo, variable y
# timestamp, con la unidad y el valor que tiene que dar el núcleo según el
# mapeo del repositorio, nunca según el evento que produjo el núcleo.
function Nuevo-Esperado {
    [pscustomobject]@{
        identidades = Nuevo-Diccionario
        conflictos = New-Object 'System.Collections.Generic.HashSet[string]'
        no_validas = New-Object 'System.Collections.Generic.List[object]'
        repetidas = 0
    }
}

# Suma una lectura al conjunto esperado. Lo que el núcleo rechazaría (fuente u
# origen sin mapeo, valor no finito, timestamp fuera del rango de InfluxDB,
# cmd/nucleo/transformar.go) no es una identidad válida: va a no_validas y no
# entra en el denominador. La misma identidad con el mismo valor cuenta una
# vez. Con otro valor es un conflicto: InfluxDB conservaría uno solo (A5, 5.3)
# y no hay un valor correcto que esperar. Sigue en el denominador, con estado
# conflicto, y deja el resultado INCONCLUSO.
function Agregar-Lectura($Esperado, $Mapeo, [string]$Fuente, [string]$Origen, [double]$Valor, [int64]$Timestamp, [string]$Procedencia) {
    $motivo = $null
    $e = $null
    if (-not $Mapeo.ContainsKey($Fuente)) { $motivo = 'la fuente no tiene mapeo' }
    elseif (-not $Mapeo[$Fuente].ContainsKey($Origen)) { $motivo = 'el origen no tiene entrada en el mapeo' }
    else { $e = $Mapeo[$Fuente][$Origen] }
    $v = $null
    if ($e) {
        $v = $Valor * $e.factor + $e.desplazamiento
        if ($Timestamp -lt ([int64]::MinValue + 2) -or $Timestamp -gt ([int64]::MaxValue - 1)) { $motivo = 'timestamp fuera del rango de InfluxDB' }
        elseif ([double]::IsNaN($v) -or [double]::IsInfinity($v)) { $motivo = 'el valor escalado no es finito' }
    }
    if ($motivo) {
        $Esperado.no_validas.Add([pscustomobject]@{ procedencia = $Procedencia; fuente = $Fuente; origen = $Origen; valor = Texto-Real $Valor; timestamp = [string]$Timestamp; motivo = $motivo })
        return
    }
    $clave = "$Fuente|$($e.activo)|$($e.variable)|$Timestamp"
    if ($Esperado.identidades.ContainsKey($clave)) {
        if ($Esperado.identidades[$clave].valor_esperado -eq $v) { $Esperado.repetidas += 1 } else { [void]$Esperado.conflictos.Add($clave) }
        return
    }
    $Esperado.identidades[$clave] = [pscustomobject]@{
        clave = $clave; fuente = $Fuente; activo = $e.activo; variable = $e.variable; unidad = $e.unidad
        timestamp = $Timestamp; valor_esperado = $v; origen = $Origen; valor_lectura = $Valor; procedencia = $Procedencia
    }
}

# Puntos de InfluxDB para las identidades esperadas: una consulta por fuente y
# activo, acotada al primer y al último timestamp esperado. Devuelve un
# diccionario clave -> lista de puntos (unidad y valor): con la unidad como
# etiqueta, la misma identidad puede tener puntos en dos series.
function Consultar-Puntos($Esperado) {
    $puntos = Nuevo-Diccionario
    $grupos = @($Esperado.identidades.Values | Group-Object { "$($_.fuente)|$($_.activo)" })
    foreach ($g in $grupos) {
        $f = $g.Group[0].fuente
        $a = $g.Group[0].activo
        if ($f -cnotmatch '\A[a-z0-9_-]+\z' -or $a -cnotmatch '\A[a-z0-9_-]+\z') { throw "Nombre fuera del alfabeto de A5: $f, $a" }
        $ts = @($g.Group | ForEach-Object { $_.timestamp } | Sort-Object)
        $q = "SELECT valor FROM telemetria WHERE fuente='$f' AND activo='$a' AND time >= $($ts[0]) AND time <= $($ts[-1]) GROUP BY variable, unidad"
        foreach ($serie in @(Consultar-Influx $q)) {
            if (-not $serie) { continue }
            foreach ($fila in $serie.values) {
                $clave = "$f|$a|$($serie.tags.variable)|$([int64]$fila[0])"
                if (-not $puntos.ContainsKey($clave)) { $puntos[$clave] = New-Object 'System.Collections.Generic.List[object]' }
                $puntos[$clave].Add([pscustomobject]@{ unidad = $serie.tags.unidad; valor = [double]$fila[1] })
            }
        }
    }
    $puntos
}

# Compara cada identidad esperada con los puntos de InfluxDB. Correcta: hay un
# punto con la misma unidad y un valor a menos de Tolerancia relativa (el
# núcleo escala en float64). Si no, falta, unidad distinta o valor distinto.
# Dos estados no dependen de los puntos: conflicto (dos valores para la misma
# identidad) y anterior al inicio (timestamp anterior al inicio de la corrida,
# con InicioNs: un punto de otra corrida con la misma identidad contaría como
# persistido). Los dos dejan el resultado INCONCLUSO. La regla del inicio no se
# aplica a lo que viene de un payload que publicar-mqtt.ps1 comprobó sin
# puntos previos antes de publicar (procedencia "publicación comprobada"),
# como el ejemplo de A5, que tiene una fecha vieja a propósito.
function Comparar-Identidades($Esperado, $Puntos, [double]$Tolerancia, $InicioNs = $null) {
    foreach ($e in $Esperado.identidades.Values) {
        $estado = 'falta'
        $encontrado = ''
        $unidades = ''
        if ($Puntos.ContainsKey($e.clave)) {
            $lista = $Puntos[$e.clave]
            $unidades = (@($lista | ForEach-Object { $_.unidad }) -join ' ')
            $encontrado = (@($lista | ForEach-Object { Texto-Real $_.valor }) -join ' ')
            $misma = @($lista | Where-Object { $_.unidad -ceq $e.unidad })
            $limite = $Tolerancia * [Math]::Max(1.0, [Math]::Abs($e.valor_esperado))
            if ($misma.Count -eq 0) { $estado = 'unidad distinta' }
            elseif (@($misma | Where-Object { [Math]::Abs($_.valor - $e.valor_esperado) -le $limite }).Count -gt 0) { $estado = 'correcta' }
            else { $estado = 'valor distinto' }
        }
        if ($null -ne $InicioNs -and $e.timestamp -lt $InicioNs -and $e.procedencia -cne 'publicación comprobada') { $estado = 'anterior al inicio' }
        if ($Esperado.conflictos.Contains($e.clave)) { $estado = 'conflicto' }
        [pscustomobject]@{
            fuente = $e.fuente; activo = $e.activo; variable = $e.variable; unidad = $e.unidad
            timestamp = [string]$e.timestamp; hora = Hora-De-Ns $e.timestamp
            valor_esperado = Texto-Real $e.valor_esperado; unidad_encontrada = $unidades; valor_encontrado = $encontrado
            estado = $estado; procedencia = $e.procedencia; origen = $e.origen
        }
    }
}

# Identidades de un payload que ya tienen puntos en InfluxDB. publicar-mqtt.ps1
# no publica si hay alguna: el punto viejo contaría como persistido.
function Puntos-Previos-De-Payload($Mapeo, [string]$Fuente, [string]$Topic, [string]$Payload, [string]$CampoTimestamp) {
    $p = Lecturas-De-Payload $Topic $Payload $CampoTimestamp
    if (-not $p.interpretado) { throw "El script no puede interpretar el payload ($($p.motivo)): no se puede comprobar si ya hay puntos" }
    $esperado = Nuevo-Esperado
    foreach ($l in $p.lecturas) { Agregar-Lectura $esperado $Mapeo $Fuente $l.origen $l.valor $l.timestamp 'publicación' }
    $puntos = Consultar-Puntos $esperado
    [pscustomobject]@{
        identidades = $esperado.identidades.Count
        previas = @($esperado.identidades.Keys | Where-Object { $puntos.ContainsKey($_) })
    }
}

# Comprime un archivo con gzip y borra el original (las capturas largas pesan
# decenas de MB sin comprimir). Wireshark y tshark abren el .gz directamente.
function Comprimir([string]$Ruta) {
    $destino = "$Ruta.gz"
    if (Test-Path -LiteralPath $destino) { throw "El archivo $destino ya existe y no se sobrescribe" }
    $entrada = [IO.File]::OpenRead($Ruta)
    $salida = [IO.File]::Create($destino)
    $gz = New-Object IO.Compression.GZipStream($salida, [IO.Compression.CompressionMode]::Compress)
    try { $entrada.CopyTo($gz) } finally { $gz.Dispose(); $salida.Dispose(); $entrada.Dispose() }
    Remove-Item -LiteralPath $Ruta
    $destino
}
