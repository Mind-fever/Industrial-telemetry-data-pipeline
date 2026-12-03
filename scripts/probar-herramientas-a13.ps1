# Pruebas de las herramientas de A13, antes de usarlas en una corrida. No
# levanta el middleware.
#
#   analisis:      analizar-regimen.ps1 sobre carpetas armadas con datos
#                  inventados (lo dicen sus valores redondos): una corrida
#                  completa y una variante por cada observación que puede
#                  faltar. Cada caso fija el resultado esperado a mano.
#   contenedores:  cgroup-recursos.ps1, muestrear-recursos.ps1 (columna
#                  hora_fin) y datos-estacion.ps1 contra un contenedor de
#                  juguete (alpine:3.24.4, la base de las imágenes propias) con
#                  las etiquetas de Compose del proyecto descartable
#                  prueba-a13-herramientas y los límites de un componente
#                  propio (0,25 núcleos y 32 MiB sin swap).
#
# Escribe resultados.txt (una línea PASA o FALLA por caso) y termina con
# código 1 si alguno falla.
#
#   $c = .\scripts\nueva-corrida.ps1 -Base docs\validation\metrics-analysis -Escenario prueba-herramientas
#   .\scripts\probar-herramientas-a13.ps1 -Carpeta $c
param(
    [Parameter(Mandatory)] [string]$Carpeta,
    [ValidateSet('todo', 'analisis', 'contenedores')] [string]$Parte = 'todo'
)
. $PSScriptRoot\comun.ps1
Comprobar-Carpeta $Carpeta
$Carpeta = (Resolve-Path -LiteralPath $Carpeta).Path
$rutaResultados = Archivo $Carpeta 'resultados.txt'
$resultados = New-Object 'System.Collections.Generic.List[string]'

function Prueba([string]$Nombre, [scriptblock]$Cuerpo) {
    try { & $Cuerpo; $resultados.Add("PASA  $Nombre") }
    catch { $resultados.Add("FALLA $Nombre ($($_.Exception.Message))") }
}
function Igual($Obtenido, $Esperado, [string]$Que) {
    if ("$Obtenido" -cne "$Esperado") { throw "${Que}: se obtuvo '$Obtenido', se esperaba '$Esperado'" }
}
function Contiene($Obtenido, [string]$Esperado, [string]$Que) {
    if ("$Obtenido".IndexOf($Esperado, [StringComparison]::Ordinal) -lt 0) { throw "${Que}: se obtuvo '$Obtenido', se esperaba que contuviera '$Esperado'" }
}

# ---------------------------------------------------------------------------
# Datos inventados de una corrida de 120 s.
$T0 = Ns-De-Hora '2026-12-02T10:00:00.000-03:00'
$NsPorS = [int64]1000000000
$Fin = $T0 + 120 * $NsPorS
$Base = $T0 - 25 * $NsPorS   # primera muestra de contadores; después, cada 10 s

function Hora-Ns([int64]$Ns) {
    [DateTimeOffset]::FromUnixTimeMilliseconds([int64]($Ns / 1000000)).ToOffset([TimeSpan]::FromHours(-3)).ToString('yyyy-MM-ddTHH:mm:ss.fffzzz')
}

# Devuelve un objeto con las tablas de una corrida completa, que cada caso
# modifica antes de escribirlas.
function Datos-Base {
    $d = [ordered]@{}
    $d.linea = @(
        [pscustomobject]@{ hora = Hora-Ns $T0; ns = [string]$T0; evento = 'Inicio de la medición'; detalle = '' }
        [pscustomobject]@{ hora = Hora-Ns $Fin; ns = [string]$Fin; evento = 'Fin de la medición'; detalle = '' }
    )
    $cont = New-Object System.Collections.Generic.List[object]
    for ($k = 0; $k -le 16; $k++) {
        $ts = $Base + $k * 10 * $NsPorS
        $t = ($ts - $Base) / $NsPorS
        foreach ($a in 'adaptador-modbus-01', 'adaptador-mqtt-01') {
            $cont.Add([pscustomobject][ordered]@{ hora_ns = [string]$ts; componente = $a; stream = ''; arranque = '111'; leidas = [string](30 * $t); enviadas = [string](30 * $t); rechazadas = '0'; descartadas = '0'; pendientes = '0'; metricas_no_publicadas = '0'; consultas_fallidas = '0'; recibidas = ''; publicadas = ''; duplicadas = ''; rechazos_stream = ''; fallos_publicacion = ''; escritos = ''; reentregas = ''; escrituras_fallidas = ''; rechazos_influx = ''; rechazos_genericos = ''; terminados = ''; errores_confirmacion = '' })
        }
        $cont.Add([pscustomobject][ordered]@{ hora_ns = [string]$ts; componente = 'nucleo'; stream = ''; arranque = '222'; leidas = ''; enviadas = ''; rechazadas = '0'; descartadas = ''; pendientes = ''; metricas_no_publicadas = '0'; consultas_fallidas = ''; recibidas = [string](60 * $t); publicadas = [string](60 * $t); duplicadas = '0'; rechazos_stream = '0'; fallos_publicacion = '0'; escritos = ''; reentregas = ''; escrituras_fallidas = ''; rechazos_influx = ''; rechazos_genericos = ''; terminados = ''; errores_confirmacion = '' })
        $cont.Add([pscustomobject][ordered]@{ hora_ns = [string]$ts; componente = 'persistencia'; stream = 'telemetria'; arranque = '333'; leidas = ''; enviadas = ''; rechazadas = ''; descartadas = ''; pendientes = ''; metricas_no_publicadas = '0'; consultas_fallidas = ''; recibidas = ''; publicadas = ''; duplicadas = ''; rechazos_stream = ''; fallos_publicacion = ''; escritos = [string](60 * $t); reentregas = '0'; escrituras_fallidas = '0'; rechazos_influx = '0'; rechazos_genericos = '0'; terminados = '0'; errores_confirmacion = '0' })
        $cont.Add([pscustomobject][ordered]@{ hora_ns = [string]$ts; componente = 'persistencia'; stream = 'metricas'; arranque = '333'; leidas = ''; enviadas = ''; rechazadas = ''; descartadas = ''; pendientes = ''; metricas_no_publicadas = ''; consultas_fallidas = ''; recibidas = ''; publicadas = ''; duplicadas = ''; rechazos_stream = ''; fallos_publicacion = ''; escritos = [string]($k * 10); reentregas = '0'; escrituras_fallidas = '0'; rechazos_influx = ''; rechazos_genericos = ''; terminados = ''; errores_confirmacion = '' })
    }
    $d.contadores = $cont
    # Latencia: en cada toma de la persistencia, 300 eventos por fuente con
    # media 50 ms, p50 40 ms, p95 80 ms y máximo 100 ms; la toma 6 (T0 + 35 s)
    # de modbus tiene 100 eventos con media 200 ms, p95 300 ms y máximo 400 ms.
    $lat = New-Object System.Collections.Generic.List[object]
    for ($k = 0; $k -le 16; $k++) {
        $ts = $Base + $k * 10 * $NsPorS
        foreach ($f in 'modbus-01', 'mqtt-01') {
            $l = [pscustomobject][ordered]@{ hora_ns = [string]$ts; fuente = $f; eventos = '300'; excluidas = '0'; max_ns = '100000000'; media_ns = '50000000'; p50_ns = '40000000'; p95_ns = '80000000' }
            if ($k -eq 6 -and $f -eq 'modbus-01') { $l.eventos = '100'; $l.media_ns = '200000000'; $l.p95_ns = '300000000'; $l.max_ns = '400000000' }
            $lat.Add($l)
        }
    }
    $d.latencia = $lat
    $d.conteo = @(
        [pscustomobject]@{ fuente = 'modbus-01'; desde_ns = [string]$T0; hasta_ns = [string]$Fin; puntos = '3600' }
        [pscustomobject]@{ fuente = 'mqtt-01'; desde_ns = [string]$T0; hasta_ns = [string]$Fin; puntos = '3600' }
    )
    # Recursos: tomas de 3 s que empiezan en T0 - 9 + 10 k (k de 0 a 12): la
    # primera queda fuera de la ventana y las otras 12 (de T0 + 1 a T0 + 111)
    # adentro. Dos tomas más cruzan un borde: T0 - 1 y Fin - 1.
    $mem = [ordered]@{ 'nats' = 50MB; 'influxdb' = 200MB; 'adaptador-modbus' = 10MB; 'adaptador-mqtt' = 11MB; 'nucleo' = 12MB; 'persistencia' = 13MB; 'grafana' = 100MB; 'simulador-modbus' = 5MB }
    $cpu = [ordered]@{ 'nats' = '10.00'; 'influxdb' = '20.00'; 'adaptador-modbus' = '2.00'; 'adaptador-mqtt' = '2.00'; 'nucleo' = '3.00'; 'persistencia' = '3.00'; 'grafana' = '1.00'; 'simulador-modbus' = '1.00' }
    $rec = New-Object System.Collections.Generic.List[object]
    $tomas = @()
    for ($k = 0; $k -le 12; $k++) { $tomas += ,@(($T0 - 9 * $NsPorS + $k * 10 * $NsPorS), 3) }
    $tomas += ,@(($T0 - 1 * $NsPorS), 3)      # cruza el inicio
    $tomas += ,@(($Fin - 1 * $NsPorS), 3)     # cruza el fin
    $j = 0
    foreach ($tm in $tomas) {
        $j++
        foreach ($s in $mem.Keys) {
            $m = $mem[[string]$s]
            if ($j -eq 5 -and $s -eq 'influxdb') { $m = 300MB }   # pico de la toma 5 (T0 + 31 s)
            $rec.Add([pscustomobject][ordered]@{ hora = Hora-Ns $tm[0]; servicio = $s; contenedor = "x-$s-1"; estado = 'running'; cpu_pct_100_es_un_nucleo = $cpu[[string]$s]; limite_cpu_pct_100_es_un_nucleo = '25'; memoria_bytes = [string]$m; limite_memoria_bytes = '33554432'; pids = '5'; cpu_texto = ''; memoria_texto = ''; hora_fin = Hora-Ns ($tm[0] + $tm[1] * $NsPorS) })
        }
    }
    $d.recursos = $rec
    $d.ausentes = @()
    $lim = [ordered]@{ 'nats' = @('0.5', 201326592); 'influxdb' = @('0.5', 369098752); 'adaptador-modbus' = @('0.25', 33554432); 'adaptador-mqtt' = @('0.25', 33554432); 'nucleo' = @('0.25', 33554432); 'persistencia' = @('0.25', 33554432); 'grafana' = @('1', 536870912); 'simulador-modbus' = @('0', 0) }
    $d.contenedores = @($lim.Keys | ForEach-Object { [pscustomobject]@{ servicio = $_; cpu_nucleos = $lim[[string]$_][0]; memoria_bytes = [string]$lim[[string]$_][1] } })
    # cgroup: 120 s de uptime entre lecturas; CPU media de cada servicio igual
    # a su cuota x 0,4; 1.200 períodos, 12 frenados (1 %); memoria máxima que
    # sube en los propios y no en NATS, InfluxDB y Grafana.
    $cgI = New-Object System.Collections.Generic.List[object]; $cgF = New-Object System.Collections.Generic.List[object]
    foreach ($s in 'nats', 'influxdb', 'adaptador-modbus', 'adaptador-mqtt', 'nucleo', 'persistencia', 'grafana') {
        $cuota = [double]$lim[[string]$s][0]
        $quota = [string][int64]($cuota * 100000)
        $propio = $s -notin 'nats', 'influxdb', 'grafana'
        # Lecturas externas: de T0 + 1 a T0 + 1,1 s y de Fin + 1 a Fin + 1,1 s.
        foreach ($par in @(@($cgI, 1000.00, 1000.02, [int64]5e9, 100, 1, 20MB, (Hora-Ns ($T0 + 1000 * 1000000)), (Hora-Ns ($T0 + 1100 * 1000000))), @($cgF, 1120.00, 1120.02, [int64](5e9 + $cuota * 0.4 * 120e9), 1300, 13, $(if ($propio) { 22MB } else { 20MB }), (Hora-Ns ($Fin + 1000 * 1000000)), (Hora-Ns ($Fin + 1100 * 1000000))))) {
            $par[0].Add([pscustomobject][ordered]@{ servicio = $s; estado = 'observado'; contenedor_id = "id-$s"; iniciado = '2026-12-02T12:00:00Z'; reinicios = '0'; hora_antes = $par[7]; hora_despues = $par[8]
                    uptime_antes = Texto-Real $par[1]; uptime_despues = Texto-Real $par[2]; cgroup_memoria = "/docker/id-$s"; cpuacct_usage = [string]$par[3]; cpu_nr_periods = [string]$par[4]; cpu_nr_throttled = [string]$par[5]; cpu_throttled_time = '6000000000'
                    cfs_quota_us = $quota; cfs_period_us = '100000'; mem_usage_in_bytes = '1'; mem_max_usage_in_bytes = [string]$par[6]; mem_limit_in_bytes = [string]$lim[[string]$s][1]; mem_failcnt = '0'
                    'mem_memsw.limit_in_bytes' = [string]$lim[[string]$s][1]; 'mem_memsw.max_usage_in_bytes' = [string]$par[6]; 'mem_memsw.failcnt' = '0'; oom_oom_kill = '0'; oom_under_oom = '0'
                    stat_total_cache = '0'; stat_total_rss = '0'; stat_total_inactive_file = '0'; stat_total_active_file = '0' })
        }
    }
    $d.cgI = $cgI; $d.cgF = $cgF
    $d.consumidores = @(
        [pscustomobject]@{ hora = Hora-Ns ($T0 + 30 * $NsPorS); stream = 'TELEMETRIA'; consumidor = 'persistencia'; pendientes = '0'; sin_confirmar = '7'; reentregados = '0'; piso_confirmacion_stream = '1' }
    )
    [pscustomobject]$d
}

function Escribir-Caso([string]$Nombre, $D, [switch]$SinHoraFin) {
    $c = Join-Path $Carpeta $Nombre
    New-Item -ItemType Directory -Path $c | Out-Null
    $D.linea | Export-Csv -LiteralPath (Join-Path $c 'linea-de-tiempo.csv') -NoTypeInformation -Encoding UTF8
    $D.contadores | Export-Csv -LiteralPath (Join-Path $c 'influx-contadores.csv') -NoTypeInformation -Encoding UTF8
    $D.latencia | Export-Csv -LiteralPath (Join-Path $c 'influx-latencia.csv') -NoTypeInformation -Encoding UTF8
    $D.conteo | Export-Csv -LiteralPath (Join-Path $c 'influx-telemetria-conteo.csv') -NoTypeInformation -Encoding UTF8
    if ($SinHoraFin) { $D.recursos | Select-Object * -ExcludeProperty hora_fin | Export-Csv -LiteralPath (Join-Path $c 'recursos.csv') -NoTypeInformation -Encoding UTF8 }
    else { $D.recursos | Export-Csv -LiteralPath (Join-Path $c 'recursos.csv') -NoTypeInformation -Encoding UTF8 }
    if (@($D.ausentes).Count -gt 0) { $D.ausentes | Export-Csv -LiteralPath (Join-Path $c 'muestras-ausentes.csv') -NoTypeInformation -Encoding UTF8 }
    $D.contenedores | Export-Csv -LiteralPath (Join-Path $c 'contenedores.csv') -NoTypeInformation -Encoding UTF8
    $D.cgI | Export-Csv -LiteralPath (Join-Path $c 'cgroup-inicio.csv') -NoTypeInformation -Encoding UTF8
    $D.cgF | Export-Csv -LiteralPath (Join-Path $c 'cgroup-fin.csv') -NoTypeInformation -Encoding UTF8
    $D.consumidores | Export-Csv -LiteralPath (Join-Path $c 'consumidores.csv') -NoTypeInformation -Encoding UTF8
    $c
}

# Corre el análisis en un proceso aparte y devuelve sus salidas.
function Analizar([string]$C) {
    $r = Script-Con-Plazo (Join-Path $PSScriptRoot 'analizar-regimen.ps1') @('-Carpeta', $C) 300 (Join-Path $C 'salida-analisis.txt')
    if ($r.vencido -or $r.codigo -ne 0) { throw "analizar-regimen.ps1 terminó con código $($r.codigo): $((Get-Content -LiteralPath (Join-Path $C 'salida-analisis.txt') -Encoding UTF8) -join ' | ')" }
    [pscustomobject]@{
        texto = (Get-Content -LiteralPath (Join-Path $C 'regimen.txt') -Encoding UTF8)
        tasas = @(Import-Csv -LiteralPath (Join-Path $C 'regimen-tasas.csv') -Encoding UTF8)
        latencia = @(Import-Csv -LiteralPath (Join-Path $C 'regimen-latencia.csv') -Encoding UTF8)
        ventanas = @(Import-Csv -LiteralPath (Join-Path $C 'regimen-latencia-ventanas.csv') -Encoding UTF8)
        recursos = @(Import-Csv -LiteralPath (Join-Path $C 'regimen-recursos.csv') -Encoding UTF8)
        ausencias = @(Import-Csv -LiteralPath (Join-Path $C 'regimen-ausencias.csv') -Encoding UTF8)
    }
}
function Tasa-De($A, [string]$Etapa, [string]$Fuente, [string]$Campo) {
    $t = @($A.tasas | Where-Object { $_.etapa -ceq $Etapa -and $_.fuente -ceq $Fuente -and $_.campo -ceq $Campo })
    if ($t.Count -ne 1) { throw "regimen-tasas.csv tiene $($t.Count) filas de $Etapa $Fuente $Campo" }
    $t[0]
}
function Fila-De($Filas, [string]$Columna, [string]$Valor) {
    $f = @($Filas | Where-Object { $_.$Columna -ceq $Valor })
    if ($f.Count -ne 1) { throw "se esperaba una fila con $Columna $Valor y hay $($f.Count)" }
    $f[0]
}

if ($Parte -in 'todo', 'analisis') {
    Prueba 'corrida completa: tasas, latencia y recursos con los valores calculados a mano' {
        $a = Analizar (Escribir-Caso 'caso-completa' (Datos-Base))
        Igual $a.texto[0] 'estado: observado' 'estado'
        # Muestras de T0 + 5 s a T0 + 115 s: 110 s, 91,67 % de 120 s.
        $t = Tasa-De $a 'adaptador' 'modbus-01' 'leidas'
        Igual $t.por_segundo '30' 'lecturas/s de modbus'; Igual $t.segundos '110'; Igual $t.cobertura_pct '91.67' 'cobertura'
        Igual $t.incremento '3300' 'incremento'
        Igual (Tasa-De $a 'nucleo' '' 'publicadas').por_segundo '60' 'publicados por el núcleo'
        Igual (Tasa-De $a 'persistencia' '' 'escritos').por_segundo '60' 'escritos por la persistencia'
        Igual (Tasa-De $a 'influxdb' 'mqtt-01' 'puntos por timestamp').por_segundo '30' 'contraste de InfluxDB'
        Igual (Tasa-De $a 'prevista' 'modbus-01' '').por_segundo '30' 'prevista'
        # Latencia de modbus: tomas de T0 + 15 a T0 + 115 (11 períodos enteros
        # dentro de la ventana; el de T0 + 5 empieza antes). 10 x 300 eventos
        # a 50 ms y 100 a 200 ms: (150.000 + 20.000) / 3.100 = 54,839 ms.
        $l = Fila-De $a.latencia 'fuente' 'modbus-01'
        Igual $l.ventanas '11' 'ventanas'; Igual $l.observadas '11'; Igual $l.eventos_validos '3100' 'eventos'
        Igual $l.media_ponderada_ms '54.839' 'media ponderada'; Igual $l.maximo_ms '400' 'máximo'
        Igual $l.p95_por_ventana_min_ms '80'; Igual $l.p95_por_ventana_mediana_ms '80'; Igual $l.p95_por_ventana_max_ms '300'
        Igual $l.tomas_persistencia_s '110' 'tomas de la persistencia (s)'; Igual $l.tomas_persistencia_pct '91.67'
        Igual $l.cobertura_fuente_s '110' 'cobertura de modbus (s)'; Igual $l.cobertura_fuente_pct '91.67' 'cobertura de modbus'
        Contiene ($a.texto -join "`n") 'síntesis de las ventanas, no un p95 de la corrida' 'rótulo de los p95'
        # Recursos: tomas de T0 + 1 a T0 + 111 (12), dos cruzan un borde.
        Contiene ($a.texto -join "`n") '12 tomas dentro de la ventana, 2 que cruzan un borde' 'tomas'
        $n = Fila-De $a.recursos 'servicio' 'nucleo'
        Igual $n.cgroup_cpu_media_nucleos '0.1' 'CPU media del cgroup'; Igual $n.cgroup_cpu_media_pct_cuota '40' '% de la cuota'
        Igual $n.periodos_frenados_pct '1' 'períodos frenados'; Igual $n.cgroup_intervalo_s '120' 'intervalo'
        Igual $n.memoria_max_entre_lecturas_cgroup '22 MiB: máximo alcanzado entre las dos lecturas del cgroup' 'máximo de un propio'
        Contiene (Fila-De $a.recursos 'servicio' 'influxdb').memoria_max_entre_lecturas_cgroup 'no se superó el máximo histórico inicial de 20 MiB' 'máximo de InfluxDB'
        Igual $n.cgroup_desde '2026-12-02T10:00:01.000-03:00' 'inicio del intervalo del cgroup'; Igual $n.cgroup_hasta '2026-12-02T10:02:01.100-03:00' 'fin del intervalo del cgroup'
        Contiene ($a.texto -join "`n") 'intervalo del cgroup: lectura externa de inicio desde 2026-12-02T10:00:01.000-03:00, lectura de fin hasta 2026-12-02T10:02:01.100-03:00' 'intervalo en el resumen'
        Contiene ($a.texto -join "`n") 'ventana nominal: 2026-12-02T10:00:00.000-03:00 a 2026-12-02T10:02:00.000-03:00' 'ventana en el resumen'
        Igual $n.cpu_media_muestreada_nucleos '0.03' 'CPU muestreada'; Igual $n.memoria_max_muestreada_mib '12' 'memoria muestreada'
        # Pico conjunto: 50 + 300 + 10 + 11 + 12 + 13 = 396 MiB en la toma de T0 + 31 s.
        Contiene ($a.texto -join "`n") 'memoria 396 de 672 MiB (58.9 %) a las 2026-12-02T10:00:31.000-03:00' 'pico conjunto'
        Contiene ($a.texto -join "`n") 'CPU media del cgroup entre sus dos lecturas: 0.8 núcleos de 2 (40 %)' 'CPU de los seis'
        Igual @($a.ausencias).Count 0 'ausencias'
    }

    Prueba 'muestras de contadores ausentes: se señalan y la tasa acumulativa no cambia' {
        $d = Datos-Base
        $d.contadores = @($d.contadores | Where-Object { -not ($_.componente -eq 'nucleo' -and $_.hora_ns -in @([string]($T0 + 55 * $NsPorS), [string]($T0 + 65 * $NsPorS))) })
        $a = Analizar (Escribir-Caso 'caso-contadores-ausentes' $d)
        Igual $a.texto[0] 'estado: observado' 'estado'
        Igual (Tasa-De $a 'nucleo' '' 'publicadas').por_segundo '60' 'tasa'
        $x = Fila-De $a.ausencias 'serie' 'nucleo'
        Igual $x.que 'muestra de contadores'; Igual $x.cantidad '2' 'ausentes'; Igual $x.desde '2026-12-02T10:00:45.000-03:00'; Igual $x.hasta '2026-12-02T10:01:15.000-03:00'
        Contiene (Tasa-De $a 'nucleo' '' 'publicadas').nota '2 muestras ausentes' 'nota de la tasa'
    }

    Prueba 'reinicio de un componente en la ventana: tasa sin observación e INCONCLUSO' {
        $d = Datos-Base
        foreach ($m in $d.contadores) { if ($m.componente -eq 'adaptador-mqtt-01' -and [int64]$m.hora_ns -gt $T0 + 60 * $NsPorS) { $m.arranque = '999' } }
        $a = Analizar (Escribir-Caso 'caso-reinicio' $d)
        Contiene $a.texto[0] 'INCONCLUSO' 'estado'
        Contiene (Tasa-De $a 'adaptador' 'mqtt-01' 'leidas').nota 'se reinició' 'motivo'
        Igual (Tasa-De $a 'adaptador' 'mqtt-01' 'leidas').por_segundo '' 'sin número'
    }

    Prueba 'latencia: sin muestra de la fuente, solo excluidas y muestra de métricas ausente se distinguen' {
        $d = Datos-Base
        $t25 = [string]($T0 + 25 * $NsPorS); $t45 = [string]($T0 + 45 * $NsPorS); $t75 = [string]($T0 + 75 * $NsPorS)
        # mqtt sin fila en T0 + 25 (la persistencia tomó la muestra).
        $d.latencia = @($d.latencia | Where-Object { -not ($_.fuente -eq 'mqtt-01' -and $_.hora_ns -eq $t25) })
        # mqtt con 0 eventos y 2 excluidas en T0 + 45.
        foreach ($l in $d.latencia) { if ($l.fuente -eq 'mqtt-01' -and $l.hora_ns -eq $t45) { $l.eventos = '0'; $l.excluidas = '2'; $l.media_ns = ''; $l.p50_ns = ''; $l.p95_ns = ''; $l.max_ns = '' } }
        # Sin toma de la persistencia en T0 + 75 (ni contadores ni latencia).
        $d.latencia = @($d.latencia | Where-Object { $_.hora_ns -ne $t75 })
        $d.contadores = @($d.contadores | Where-Object { -not ($_.componente -eq 'persistencia' -and $_.hora_ns -eq $t75) })
        $a = Analizar (Escribir-Caso 'caso-latencia' $d)
        $l = Fila-De $a.latencia 'fuente' 'mqtt-01'
        # 11 períodos menos el que falta: T0 + 85 cubre sus últimos 10 s.
        Igual $l.ventanas '10' 'ventanas'; Igual $l.observadas '8' 'observadas'; Igual $l.sin_muestra_de_la_fuente '1'; Igual $l.solo_excluidas '1'
        Igual $l.muestras_ausentes '1' 'ausentes'; Igual $l.excluidas '2' 'excluidas'
        # Tomas: 10 períodos (100 s). MQTT: menos el período sin muestra; el de
        # solo excluidas cuenta como observado.
        Igual $l.tomas_persistencia_pct '83.33' 'tomas'; Igual $l.cobertura_fuente_s '90' 'cobertura de mqtt (s)'; Igual $l.cobertura_fuente_pct '75' 'cobertura de mqtt'
        Igual (Fila-De $a.latencia 'fuente' 'modbus-01').cobertura_fuente_pct '83.33' 'cobertura de modbus'
        $v = Fila-De @($a.ventanas | Where-Object { $_.fuente -eq 'mqtt-01' }) 'hasta' '2026-12-02T10:01:25.000-03:00'
        Igual $v.inicio_del_periodo 'aproximado (toma anterior ausente)' 'período después del hueco'
        Igual (Fila-De $a.ausencias 'serie' 'latencia').que 'muestra de métricas de la persistencia' 'ausencia'
        Igual $a.texto[0] 'estado: observado' 'estado'
    }

    Prueba 'latencia: falta solo una fila MQTT; baja solo la cobertura de MQTT y el período queda identificado' {
        $d = Datos-Base
        $t55 = [string]($T0 + 55 * $NsPorS)
        $d.latencia = @($d.latencia | Where-Object { -not ($_.fuente -eq 'mqtt-01' -and $_.hora_ns -eq $t55) })
        $a = Analizar (Escribir-Caso 'caso-una-fila-mqtt' $d)
        $mq = Fila-De $a.latencia 'fuente' 'mqtt-01'; $mb = Fila-De $a.latencia 'fuente' 'modbus-01'
        Igual $mq.tomas_persistencia_s '110' 'tomas (mqtt)'; Igual $mb.tomas_persistencia_s '110' 'tomas (modbus)'
        Igual $mb.cobertura_fuente_s '110' 'cobertura de modbus'; Igual $mb.cobertura_fuente_pct '91.67'
        Igual $mq.cobertura_fuente_s '100' 'cobertura de mqtt: 10 s menos'; Igual $mq.cobertura_fuente_pct '83.33'
        Igual $mq.sin_muestra_de_la_fuente '1'; Igual $mq.observadas '10'
        $x = Fila-De $a.ausencias 'serie' 'latencia mqtt-01'
        Igual $x.que 'muestra de latencia de la fuente'; Igual $x.desde '2026-12-02T10:00:45.000-03:00'; Igual $x.hasta '2026-12-02T10:00:55.000-03:00'
        Igual (Fila-De @($a.ventanas | Where-Object { $_.fuente -eq 'mqtt-01' }) 'hasta' '2026-12-02T10:00:55.000-03:00').estado 'sin muestra de la fuente'
        # Media y percentiles solo con las 10 ventanas válidas de MQTT; Modbus no cambia.
        Igual $mq.eventos_validos '3000' 'eventos de mqtt'; Igual $mq.media_ponderada_ms '50'; Igual $mq.p95_por_ventana_max_ms '80'
        Igual $mb.eventos_validos '3100' 'eventos de modbus'; Igual $mb.media_ponderada_ms '54.839'
        Igual $a.texto[0] 'estado: observado' 'estado'
    }

    Prueba 'recursos: toma incompleta fuera del pico conjunto y toma fallida señalada' {
        $d = Datos-Base
        $h = Hora-Ns ($T0 + 31 * $NsPorS)
        $d.recursos = @($d.recursos | Where-Object { -not ($_.hora -eq $h -and $_.servicio -eq 'nucleo') })
        $d.ausentes = @([pscustomobject]@{ hora = Hora-Ns ($T0 + 50 * $NsPorS); causa = 'docker stats falló (código 1): inventado' })
        $a = Analizar (Escribir-Caso 'caso-recursos' $d)
        $txt = $a.texto -join "`n"
        Contiene $txt '11 tomas enteras dentro de la ventana con datos válidos de los seis, 1 incompletas' 'tomas completas'
        Contiene $txt 'memoria 296 de 672 MiB' 'pico sin la toma incompleta'
        Contiene $txt '1 fallidas' 'tomas fallidas'
        Igual (Fila-De $a.ausencias 'que' 'toma incompleta').detalle 'sin dato de nucleo' 'detalle'
        Igual (Fila-De $a.ausencias 'que' 'toma de docker stats').detalle 'docker stats falló (código 1): inventado'
    }

    Prueba 'cgroup de otro contenedor al fin: CPU sin observación e INCONCLUSO' {
        $d = Datos-Base
        foreach ($f in $d.cgF) { if ($f.servicio -eq 'nats') { $f.contenedor_id = 'otro' } }
        $a = Analizar (Escribir-Caso 'caso-cgroup' $d)
        Contiene $a.texto[0] 'CPU del cgroup sin observación en nats' 'estado'
        Contiene (Fila-De $a.recursos 'servicio' 'nats').nota 'no son del mismo contenedor' 'motivo'
        Contiene ($a.texto -join "`n") 'CPU media del cgroup entre sus dos lecturas: sin observación (5 de 6 contenedores)' 'total'
    }

    Prueba 'recursos.csv sin hora_fin (formato de A12): se señala y se ubica cada toma por su hora' {
        $a = Analizar (Escribir-Caso 'caso-sin-hora-fin' (Datos-Base) -SinHoraFin)
        Igual (Fila-De $a.ausencias 'que' 'hora de fin de las tomas').serie 'recursos'
        # Sin hora_fin, la toma de T0 - 1 queda fuera y la de Fin - 1 dentro.
        Contiene ($a.texto -join "`n") '13 tomas dentro de la ventana, 0 que cruzan un borde' 'tomas'
    }

    Prueba 'el análisis no sobrescribe' {
        $c = Join-Path $Carpeta 'caso-completa'
        $r = Script-Con-Plazo (Join-Path $PSScriptRoot 'analizar-regimen.ps1') @('-Carpeta', $c) 120 (Join-Path $Carpeta 'salida-sobrescribe.txt')
        if ($r.codigo -eq 0) { throw 'terminó bien sobre una carpeta ya analizada' }
        Contiene ((Get-Content -LiteralPath (Join-Path $Carpeta 'salida-sobrescribe.txt') -Encoding UTF8) -join ' ') 'no se sobrescribe' 'motivo'
    }
}

if ($Parte -in 'todo', 'contenedores') {
    $proy = 'prueba-a13-herramientas'
    $juguete = "$proy-nucleo-1"
    Ejecutar-Nativo { docker rm -f $juguete } | Out-Null
    $id = (Ejecutar-Nativo { docker run -d --name $juguete --label "com.docker.compose.project=$proy" --label com.docker.compose.service=nucleo --memory 32m --memory-swap 32m --cpus 0.25 alpine:3.24.4 sh -c 'while true; do :; done' }) -join ''
    try {
        Exigir-Exito 'docker run del juguete'
        Prueba 'cgroup-recursos: lee la cuota, el límite y el cgroup del contenedor' {
            $c = Join-Path $Carpeta 'contenedor-cgroup'; New-Item -ItemType Directory -Path $c | Out-Null
            $r = Script-Con-Plazo (Join-Path $PSScriptRoot 'cgroup-recursos.ps1') @('-Carpeta', $c, '-Proyecto', $proy, '-Momento', 'inicio', '-Servicios', 'nucleo') 120 (Join-Path $c 'salida.txt')
            Igual $r.codigo 0 'código'
            $f = Fila-De @(Import-Csv -LiteralPath (Join-Path $c 'cgroup-inicio.csv') -Encoding UTF8) 'servicio' 'nucleo'
            Igual $f.estado 'observado'; Igual $f.cfs_quota_us '25000'; Igual $f.cfs_period_us '100000'; Igual $f.mem_limit_in_bytes '33554432'
            Igual $f.'mem_memsw.limit_in_bytes' '33554432' 'sin swap'
            Igual $f.cgroup_memoria "/docker/$($f.contenedor_id)" 'cgroup del contenedor'
            Start-Sleep -Seconds 3
            $r = Script-Con-Plazo (Join-Path $PSScriptRoot 'cgroup-recursos.ps1') @('-Carpeta', $c, '-Proyecto', $proy, '-Momento', 'fin', '-Servicios', 'nucleo') 120 (Join-Path $c 'salida-fin.txt')
            $g = Fila-De @(Import-Csv -LiteralPath (Join-Path $c 'cgroup-fin.csv') -Encoding UTF8) 'servicio' 'nucleo'
            # El juguete gira sin parar: con 0,25 núcleos de cuota tiene que
            # usar cerca de 0,25 y quedar frenado en casi todos los períodos.
            $dt = ([double]$g.uptime_antes - [double]$f.uptime_antes)
            $cpu = ([int64]$g.cpuacct_usage - [int64]$f.cpuacct_usage) / 1e9 / $dt
            if ($cpu -lt 0.2 -or $cpu -gt 0.27) { throw "CPU media $cpu núcleos, se esperaba cerca de 0,25" }
            if ([int64]$g.cpu_nr_throttled -le [int64]$f.cpu_nr_throttled) { throw 'no aumentaron los períodos frenados' }
        }
        Prueba 'cgroup-recursos: servicio ausente y contenedor detenido quedan sin observación' {
            Ejecutar-Nativo { docker stop -t 1 $juguete } | Out-Null
            $c = Join-Path $Carpeta 'contenedor-detenido'; New-Item -ItemType Directory -Path $c | Out-Null
            $r = Script-Con-Plazo (Join-Path $PSScriptRoot 'cgroup-recursos.ps1') @('-Carpeta', $c, '-Proyecto', $proy, '-Momento', 'inicio', '-Servicios', 'nucleo,nats') 120 (Join-Path $c 'salida.txt')
            Igual $r.codigo 0 'código'
            $f = @(Import-Csv -LiteralPath (Join-Path $c 'cgroup-inicio.csv') -Encoding UTF8)
            Contiene (Fila-De $f 'servicio' 'nucleo').estado 'sin observación: el contenedor no corre' 'detenido'
            Contiene (Fila-De $f 'servicio' 'nats').estado 'sin observación: el proyecto no tiene el servicio nats' 'ausente'
            Igual (Fila-De $f 'servicio' 'nucleo').cpuacct_usage '' 'sin número'
            Ejecutar-Nativo { docker start $juguete } | Out-Null
        }
        Prueba 'muestrear-recursos: cada toma lleva hora y hora_fin' {
            $c = Join-Path $Carpeta 'contenedor-recursos'; New-Item -ItemType Directory -Path $c | Out-Null
            $r = Script-Con-Plazo (Join-Path $PSScriptRoot 'muestrear-recursos.ps1') @('-Carpeta', $c, '-Proyecto', $proy, '-DuracionSegundos', '8', '-IntervaloSegundos', '1') 120 (Join-Path $c 'salida.txt')
            Igual $r.codigo 0 'código'
            $f = @(Import-Csv -LiteralPath (Join-Path $c 'recursos.csv') -Encoding UTF8)
            if ($f.Count -lt 2) { throw "solo $($f.Count) tomas" }
            foreach ($x in $f) { if ((Ns-De-Hora $x.hora_fin) -lt (Ns-De-Hora $x.hora)) { throw "hora_fin $($x.hora_fin) anterior a hora $($x.hora)" } }
            Igual $f[0].limite_cpu_pct_100_es_un_nucleo '25' 'cuota'
        }
        Prueba 'datos-estacion: equipo, máquina de Docker con cgroup y arquitectura de las imágenes' {
            $c = Join-Path $Carpeta 'contenedor-estacion'; New-Item -ItemType Directory -Path $c | Out-Null
            $r = Script-Con-Plazo (Join-Path $PSScriptRoot 'datos-estacion.ps1') @('-Carpeta', $c, '-Proyecto', $proy) 120 (Join-Path $c 'salida.txt')
            Igual $r.codigo 0 'código'
            $t = (Get-Content -LiteralPath (Join-Path $c 'estacion.txt') -Encoding UTF8) -join "`n"
            Contiene $t 'procesador: ' 'procesador'; Contiene $t 'máquina de Docker: kernel ' 'kernel'; Contiene $t ', cgroup v' 'cgroup'
            Contiene $t 'imagen de nucleo: linux/amd64' 'arquitectura'
            if ($t -match 'bater|energ') { throw 'registra energía o batería' }
        }
    }
    finally { Ejecutar-Nativo { docker rm -f $juguete } | Out-Null }
}

$resultados | Set-Content -LiteralPath $rutaResultados -Encoding UTF8
$resultados
$fallas = @($resultados | Where-Object { $_.StartsWith('FALLA') }).Count
"$($resultados.Count) casos, $fallas fallas"
if ($fallas -gt 0) { exit 1 }
