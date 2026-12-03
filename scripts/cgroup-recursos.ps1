# Lee los contadores del cgroup de cada contenedor del middleware y de Grafana
# al inicio o al fin de la medición de A13 (A4, 4.7). Complementa a
# muestrear-recursos.ps1: docker stats da una toma cada varios segundos, y el
# pico que encuentra depende de ese muestreo. El cgroup cuenta todo:
#
#   CPU:      cpuacct.usage (ns de CPU usados desde que arrancó el contenedor)
#             y cpu.stat (períodos de la cuota, cuántos terminaron con el
#             contenedor frenado por la cuota y cuánto tiempo).
#   Memoria:  memory.max_usage_in_bytes (máximo desde la creación del cgroup,
#             con la caché de archivos y la memoria del kernel incluidas),
#             memory.usage_in_bytes, memory.failcnt (veces que se llegó al
#             límite), oom_kill de memory.oom_control y la caché y el rss de
#             memory.stat.
#
# Docker Desktop de la estación usa cgroup v1 (docker info: CgroupVersion 1):
# no hay memory.peak de cgroup v2. El máximo no se puede reiniciar, así que el
# máximo de la ventana se deduce comparando las dos lecturas
# (analizar-regimen.ps1).
#
# La lectura se hace desde afuera, con un contenedor auxiliar descartable
# (alpine, la base de las imágenes propias) que monta la jerarquía de cgroups
# de la máquina de Docker en solo lectura y lee los siete contenedores con un
# solo comando. Leer con docker exec dentro de cada contenedor le cargaba la
# memoria y la CPU del sh y del cat a ese mismo contenedor, y su máximo de
# memoria podía subir por la lectura misma (prueba corta del paso 1,
# 02/12/2026). Así no se crea ningún proceso dentro de los contenedores
# medidos, y las siete lecturas quedan a milisegundos entre sí.
#
# El tiempo entre dos momentos sale de /proc/uptime de la máquina de Docker
# (centésimas de segundo), leído antes y después de las siete lecturas: es el
# mismo reloj que cuenta la CPU.
#
# Para que inicio y fin sean del mismo contenedor se guardan su ID y su
# State.StartedAt (docker inspect, antes y después de leer), y el directorio
# leído es el del ID (/docker/<ID> en cada controlador). Un contenedor que no
# corre, un directorio que no existe o un campo que falta dejan la fila "sin
# observación", nunca un cero.
#
# Archivos: cgroup-<momento>.csv (una fila por servicio) y
# cgroup-<momento>-crudo.txt (la salida del contenedor auxiliar, tal como
# llegó).
#
#   .\scripts\cgroup-recursos.ps1 -Carpeta $c -Proyecto ensayo-a13-1 -Momento inicio
param(
    [Parameter(Mandatory)] [string]$Carpeta,
    [Parameter(Mandatory)] [string]$Proyecto,
    [Parameter(Mandatory)] [ValidateSet('inicio', 'fin')] [string]$Momento,
    [string[]]$Servicios = @('nats', 'influxdb', 'adaptador-modbus', 'adaptador-mqtt', 'nucleo', 'persistencia', 'grafana'),
    [int]$PlazoSegundos = 60
)
. $PSScriptRoot\comun.ps1
Comprobar-Carpeta $Carpeta
# Con powershell -File, "nucleo,nats" llega como un solo texto.
$Servicios = @($Servicios | ForEach-Object { $_.Split(',') } | Where-Object { $_ })
$rutaCsv = Archivo $Carpeta "cgroup-$Momento.csv"
$rutaCrudo = Archivo $Carpeta "cgroup-$Momento-crudo.txt"
# La misma imagen base del Dockerfile de los componentes propios.
$ImagenLectora = 'alpine:3.24.4@sha256:f59abe656b692d901e184be3445e084786602108599d2a51d229c0f5a48c71bf'

# Campos de cada contenedor: sin uno, la fila no es observada.
$Campos = @('cpuacct_usage', 'cpu_nr_periods', 'cpu_nr_throttled', 'cpu_throttled_time', 'cfs_quota_us', 'cfs_period_us',
    'mem_usage_in_bytes', 'mem_max_usage_in_bytes', 'mem_limit_in_bytes', 'mem_failcnt', 'mem_memsw.limit_in_bytes',
    'mem_memsw.max_usage_in_bytes', 'mem_memsw.failcnt', 'oom_oom_kill', 'oom_under_oom', 'stat_total_cache',
    'stat_total_rss', 'stat_total_inactive_file', 'stat_total_active_file')

# Programa de sh para un ID: cada línea sale como "<ID> <campo> <valor>". Las
# partes se unen con "; ", por eso el then lleva ":" (sh no acepta "then;").
function Lectura([string]$Id) {
    @(
        "if [ -d /cg/memory/docker/$Id ] && [ -d /cg/cpu/docker/$Id ] && [ -d /cg/cpuacct/docker/$Id ]; then :"
        "echo $Id cgroup_memoria /docker/$Id"
        "echo $Id cpuacct_usage `$(cat /cg/cpuacct/docker/$Id/cpuacct.usage)"
        "sed 's/^/$Id cpu_/' /cg/cpu/docker/$Id/cpu.stat"
        "echo $Id cfs_quota_us `$(cat /cg/cpu/docker/$Id/cpu.cfs_quota_us)"
        "echo $Id cfs_period_us `$(cat /cg/cpu/docker/$Id/cpu.cfs_period_us)"
        "for f in usage_in_bytes max_usage_in_bytes limit_in_bytes failcnt memsw.limit_in_bytes memsw.max_usage_in_bytes memsw.failcnt; do echo $Id mem_`$f `$(cat /cg/memory/docker/$Id/memory.`$f); done"
        "sed 's/^/$Id oom_/' /cg/memory/docker/$Id/memory.oom_control"
        "grep -E '^total_(cache|rss|inactive_file|active_file) ' /cg/memory/docker/$Id/memory.stat | sed 's/^/$Id stat_/'"
        "else echo $Id sin_directorio 1; fi"
    ) -join '; '
}

$antes = @{}
foreach ($k in Contenedores $Proyecto) { $antes[$k.Config.Labels.'com.docker.compose.service'] = $k }
$filas = [ordered]@{}
$leer = @()
foreach ($s in $Servicios) {
    $fila = [ordered]@{ servicio = $s; estado = ''; contenedor_id = ''; iniciado = ''; reinicios = ''; hora_antes = ''; hora_despues = ''; uptime_antes = ''; uptime_despues = ''; cgroup_memoria = '' }
    foreach ($c in $Campos) { $fila[$c] = '' }
    $k = $antes[$s]
    if (-not $k) { $fila.estado = "sin observación: el proyecto no tiene el servicio $s" }
    else {
        $fila.contenedor_id = $k.Id; $fila.iniciado = $k.State.StartedAt; $fila.reinicios = $k.RestartCount
        if (-not $k.State.Running -or $k.State.Paused) { $fila.estado = "sin observación: el contenedor no corre (Status=$($k.State.Status))" }
        else { $leer += $k.Id }
    }
    $filas[$s] = $fila
}

$crudo = New-Object System.Collections.Generic.List[string]
$horaAntes = Hora
$leidos = @{}
$uptime = @{}
$fallo = ''
if ($leer.Count -gt 0) {
    $programa = (@('echo uptime_antes $(cut -d" " -f1 /proc/uptime)') + @($leer | ForEach-Object { Lectura $_ }) + @('echo uptime_despues $(cut -d" " -f1 /proc/uptime)')) -join '; '
    $r = Nativo-Con-Plazo 'docker' @('run', '--rm', '--network', 'none', '-v', '/sys/fs/cgroup:/cg:ro', $ImagenLectora, 'sh', '-c', $programa) $PlazoSegundos
    $crudo.Add("== lectura de $horaAntes a $(Hora), código $($r.codigo)$(if ($r.vencido) { ', plazo vencido' })")
    foreach ($l in $r.salida) { $crudo.Add($l) }
    if ($r.vencido -or $r.codigo -ne 0) { $fallo = "sin observación: la lectura $(if ($r.vencido) { "no terminó en $PlazoSegundos s" } else { "falló (código $($r.codigo))" })" }
    foreach ($l in $r.salida) {
        $m = [regex]::Match($l, '\A(uptime_antes|uptime_despues) (\S+)\z')
        if ($m.Success) { $uptime[$m.Groups[1].Value] = $m.Groups[2].Value; continue }
        $m = [regex]::Match($l, '\A([0-9a-f]{64}) (\S+) (\S+)\z')
        if ($m.Success) {
            if (-not $leidos.ContainsKey($m.Groups[1].Value)) { $leidos[$m.Groups[1].Value] = @{} }
            $leidos[$m.Groups[1].Value][$m.Groups[2].Value] = $m.Groups[3].Value
        }
    }
}
$horaDespues = Hora

# El mismo contenedor y el mismo arranque antes y después de leer.
$despues = @{}
foreach ($k in Contenedores $Proyecto) { $despues[$k.Config.Labels.'com.docker.compose.service'] = $k }
foreach ($s in $Servicios) {
    $fila = $filas[$s]
    $fila.hora_antes = $horaAntes; $fila.hora_despues = $horaDespues
    if ($fila.estado) { continue }
    $fila.uptime_antes = [string]$uptime['uptime_antes']; $fila.uptime_despues = [string]$uptime['uptime_despues']
    $d = $leidos[$fila.contenedor_id]
    if ($fallo) { $fila.estado = $fallo; continue }
    if (-not $d) { $fila.estado = 'sin observación: la lectura no trajo datos de este contenedor'; continue }
    if ($d.ContainsKey('sin_directorio')) { $fila.estado = "sin observación: no existe el cgroup /docker/$($fila.contenedor_id)"; continue }
    foreach ($c in @($Campos) + 'cgroup_memoria') { if ($d.ContainsKey($c)) { $fila[$c] = $d[$c] } }
    $faltan = @($Campos | Where-Object { -not $d.ContainsKey($_) })
    if (-not $fila.uptime_antes -or -not $fila.uptime_despues) { $faltan += 'uptime' }
    $k = $despues[$s]
    if ($faltan.Count -gt 0) { $fila.estado = "sin observación: faltan $($faltan -join ', ')" }
    elseif (-not $k -or $k.Id -cne $fila.contenedor_id -or $k.State.StartedAt -cne $fila.iniciado) { $fila.estado = 'sin observación: el contenedor cambió o se reinició durante la lectura' }
    else { $fila.estado = 'observado' }
}
$lista = @($filas.Values | ForEach-Object { [pscustomobject]$_ })
$lista | Export-Csv -LiteralPath $rutaCsv -NoTypeInformation -Encoding UTF8
$crudo | Set-Content -LiteralPath $rutaCrudo -Encoding UTF8
$sin = @($lista | Where-Object { $_.estado -cne 'observado' })
"cgroup ($Momento) en $rutaCsv`: $($lista.Count - $sin.Count) de $($lista.Count) observados"
foreach ($f in $sin) { "  $($f.servicio): $($f.estado)" }
