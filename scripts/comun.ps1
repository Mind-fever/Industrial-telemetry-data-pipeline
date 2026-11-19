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
