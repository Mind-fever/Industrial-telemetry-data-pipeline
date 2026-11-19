# Guarda la configuración efectiva de una corrida y la compara con lo decidido
# (A4, 4.6 y 4.7; A9; A10). Recomendación (2) de Román al aprobar A5 y A6:
# que la configuración de JetStream reproduzca las políticas de los diagramas.
#
# Archivos: jetstream.json (streams y consumidores, de /jsz), contenedores.csv
# (límites, imagen y estado de cada contenedor del proyecto), corrida.txt
# (fecha, tablero abierto o cerrado, revisión, Docker) y comprobacion.txt (una
# línea OK o DIFERENCIA por cada valor comparado).
#
#   .\scripts\configuracion-efectiva.ps1 -Carpeta $c -Proyecto ensayo-a10-p4 -Tablero cerrado
param(
    [Parameter(Mandatory)] [string]$Carpeta,
    [Parameter(Mandatory)] [string]$Proyecto,
    # A13 mide con el tablero cerrado como condición base: cada corrida lo registra.
    [Parameter(Mandatory)] [ValidateSet('abierto', 'cerrado')] [string]$Tablero,
    [long]$TelemetriaMaxBytes = 67108864,
    [long]$MetricasMaxBytes = 16777216,
    # Servicios que tiene que tener el proyecto (docker-compose.yml, sin el
    # perfil de verificación).
    [string[]]$ServiciosEsperados = @('nats', 'influxdb', 'grafana', 'mosquitto', 'simulador-modbus', 'simulador-mqtt',
        'nucleo', 'persistencia', 'adaptador-modbus', 'adaptador-mqtt')
)
. $PSScriptRoot\comun.ps1
Comprobar-Carpeta $Carpeta
Comprobar-Puertos $Proyecto 'nats'
$rutaJs = Archivo $Carpeta 'jetstream.json'
$rutaCont = Archivo $Carpeta 'contenedores.csv'
$rutaCorrida = Archivo $Carpeta 'corrida.txt'
$rutaComp = Archivo $Carpeta 'comprobacion.txt'

$hora = Hora
$streams = Leer-Jsz
$streams | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $rutaJs -Encoding UTF8

$lineas = New-Object System.Collections.Generic.List[string]
$diferencias = 0
function Comparar([string]$que, $esperado, $observado) {
    $estado = 'OK'
    if ("$esperado" -ne "$observado") { $estado = 'DIFERENCIA'; $script:diferencias++ }
    $lineas.Add("$estado`t$que`tesperado $esperado`tobservado $observado")
}

# Streams y consumidores (A9 y A10, pasos 1 y 2).
$capacidad = @{ TELEMETRIA = $TelemetriaMaxBytes; METRICAS = $MetricasMaxBytes }
$consumidor = @{ TELEMETRIA = 'persistencia'; METRICAS = 'persistencia-metricas' }
foreach ($nombre in 'TELEMETRIA', 'METRICAS') {
    $s = $streams | Where-Object name -eq $nombre
    if (-not $s) { Comparar "stream $nombre" 'existe' 'no existe'; continue }
    Comparar "$nombre retención" 'workqueue' $s.config.retention
    Comparar "$nombre almacenamiento" 'file' $s.config.storage
    Comparar "$nombre al llenarse" 'new' $s.config.discard
    Comparar "$nombre ventana de duplicados (ns)" 120000000000 $s.config.duplicate_window
    Comparar "$nombre capacidad (bytes)" $capacidad[$nombre] $s.config.max_bytes
    $c = $s.consumer_detail | Where-Object name -eq $consumidor[$nombre]
    if (-not $c) { Comparar "consumidor $($consumidor[$nombre])" 'existe' 'no existe'; continue }
    Comparar "$($c.name) confirmación" 'explicit' $c.config.ack_policy
    Comparar "$($c.name) espera de confirmación (ns)" 30000000000 $c.config.ack_wait
    Comparar "$($c.name) máximo sin confirmar" 500 $c.config.max_ack_pending
    Comparar "$($c.name) entregas máximas" -1 $c.config.max_deliver
}

# Contenedores: límites de A4, 4.7 (memoria en bytes, CPU en núcleos) y
# GOMEMLIMIT al 90 % (A7 y A8). Swap igual a la memoria: sin swap.
$limites = @{
    'nats' = @(201326592, 0.5, '172MiB'); 'influxdb' = @(369098752, 0.5, '316MiB'); 'grafana' = @(536870912, 1.0, '460MiB')
    'nucleo' = @(33554432, 0.25, '28MiB'); 'persistencia' = @(33554432, 0.25, '28MiB')
    'adaptador-modbus' = @(33554432, 0.25, '28MiB'); 'adaptador-mqtt' = @(33554432, 0.25, '28MiB')
}
$filas = foreach ($k in Contenedores $Proyecto) {
    $servicio = $k.Config.Labels.'com.docker.compose.service'
    $env = @{}
    foreach ($e in $k.Config.Env) { $i = $e.IndexOf('='); $env[$e.Substring(0, $i)] = $e.Substring($i + 1) }
    $imagen = docker image inspect $k.Image | Desde-Json
    Exigir-Exito "docker image inspect de $servicio"
    # Las imágenes construidas en la estación no tienen digest de registro:
    # queda su ID de imagen, que identifica el contenido.
    $digest = ($imagen.RepoDigests | Select-Object -First 1)
    if (-not $digest) { $digest = 'sin digest (imagen local)' }
    $cpu = $k.HostConfig.NanoCpus / 1e9
    if ($limites.ContainsKey($servicio)) {
        $l = $limites[$servicio]
        Comparar "$servicio memoria (bytes)" $l[0] $k.HostConfig.Memory
        Comparar "$servicio memoria más swap (bytes)" $l[0] $k.HostConfig.MemorySwap
        Comparar "$servicio CPU (núcleos)" $l[1] $cpu
        Comparar "$servicio GOMEMLIMIT" $l[2] $env['GOMEMLIMIT']
    }
    [pscustomobject]@{
        servicio = $servicio; contenedor = $k.Name.TrimStart('/'); id = $k.Id; imagen = $k.Config.Image
        id_imagen = $k.Image; digest = $digest; memoria_bytes = $k.HostConfig.Memory
        memoria_mas_swap_bytes = $k.HostConfig.MemorySwap; cpu_nucleos = [string]$cpu; gomemlimit = $env['GOMEMLIMIT']
        telemetria_max_bytes = $env['TELEMETRIA_MAX_BYTES']; metricas_max_bytes = $env['METRICAS_MAX_BYTES']
        capacidad_buffer = $env['CAPACIDAD_BUFFER']; estado = $k.State.Status; reinicios = $k.RestartCount
        terminado_por_memoria = $k.State.OOMKilled; inicio = $k.State.StartedAt
    }
}
$filas | Sort-Object servicio | Export-Csv -LiteralPath $rutaCont -NoTypeInformation -Encoding UTF8

# Servicios esperados contra encontrados: uno que falta no tiene límites que
# comparar, así que se marca aparte.
$encontrados = @($filas | ForEach-Object { $_.servicio })
foreach ($s in $ServiciosEsperados) {
    if ($encontrados -notcontains $s) { $lineas.Add("DIFERENCIA: falta $s"); $diferencias++ }
}
foreach ($s in $encontrados) {
    if ($ServiciosEsperados -notcontains $s) { $lineas.Add("DIFERENCIA: servicio no esperado $s"); $diferencias++ }
}

$revision = (git rev-parse HEAD) 2>$null
$cambios = @(git status --porcelain 2>$null).Count
$info = docker info --format '{{.ServerVersion}}|{{.OperatingSystem}}|{{.Architecture}}|{{.NCPU}}|{{.MemTotal}}'
$p = $info.Split('|')
@(
    "hora: $hora"
    "proyecto: $Proyecto"
    "tablero: $Tablero"
    "revisión: $revision (archivos con cambios sin commit: $cambios)"
    "Docker: $($p[0]) en $($p[1]), $($p[2]), $($p[3]) CPU, $([math]::Round([double]$p[4] / 1GB, 2)) GiB de memoria para Docker"
    "estación: $([Environment]::OSVersion.VersionString), $env:PROCESSOR_IDENTIFIER"
) | Set-Content -LiteralPath $rutaCorrida -Encoding UTF8

$lineas | Set-Content -LiteralPath $rutaComp -Encoding UTF8
"Configuración guardada en $Carpeta ($diferencias diferencias)"
$lineas | Where-Object { $_ -like 'DIFERENCIA*' }
