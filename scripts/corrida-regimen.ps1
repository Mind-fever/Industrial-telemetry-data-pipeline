# Corrida de régimen nominal de A13: las dos fuentes a su carga de A8, el
# tablero cerrado y una ventana de medición con marcas explícitas de inicio y
# fin. Mide latencia de ingesta, eventos por segundo y recursos (anteproyecto,
# VII.B); el porcentaje persistido lo acreditó A11 y aquí no se calcula (no
# hay capturas de red: cargarían la estación).
#
#   1. Configuración efectiva (configuracion-efectiva.ps1 -Tablero cerrado),
#      con 0 diferencias exigidas, y datos de la estación (datos-estacion.ps1).
#   2. Se detienen los simuladores y se espera el drenaje (adaptadores con
#      pendientes en 0 y piso de confirmación en la última secuencia): la
#      corrida empieza desde un estado quieto, como en A12.
#   3. Se lanzan los observadores (muestrear-recursos.ps1 y
#      observar-streams.ps1) y se espera su primer archivo.
#   4. Se arrancan los simuladores y se espera -SegundosEstabilizacion.
#   5. "Inicio de la medición" en linea-de-tiempo.csv y lectura del cgroup
#      (cgroup-recursos.ps1 -Momento inicio).
#   6. -SegundosMedicion contados desde la marca de inicio, "Fin de la
#      medición" y lectura del cgroup de fin.
#   7. Se detienen los simuladores y se espera el drenaje (después de la
#      ventana: no entra en ningún cálculo). Terminan los observadores.
#   8. Logs de la corrida, extracción de InfluxDB (extraer-regimen.ps1) y
#      análisis (analizar-regimen.ps1, solo con archivos).
#
# Las funciones de espera, lanzamiento y drenaje son las de
# corrida-corte.ps1 (A12), copiadas sin la parte del corte para no tocar el
# orquestador con que se hicieron los ensayos de A12.
#
# Archivos propios: linea-de-tiempo.csv, procesos.csv, proceso-*.txt, los
# logs <servicio>-corrida.log desde el arranque de los simuladores (el de
# InfluxDB, comprimido) y corrida-regimen.txt (el resumen). Código 0 si la
# corrida está completa y el análisis observado; 2 si el análisis quedó
# INCONCLUSO; 1 si la corrida no sirve.
#
#   .\scripts\corrida-regimen.ps1 -Carpeta $c -Proyecto ensayo-a13-1
param(
    [Parameter(Mandatory)] [string]$Carpeta,
    [Parameter(Mandatory)] [string]$Proyecto,
    [ValidateRange(0, 3600)] [int]$SegundosEstabilizacion = 300,
    [ValidateRange(60, 14400)] [int]$SegundosMedicion = 3600,
    [int]$DrenajeMaximoSegundos = 180,
    [int]$IntervaloRecursosSegundos = 5,
    [int]$PlazoListaSegundos = 90,
    [int]$PlazoComposeSegundos = 120
)
. $PSScriptRoot\comun.ps1
Comprobar-Carpeta $Carpeta
$Carpeta = (Resolve-Path -LiteralPath $Carpeta).Path
Comprobar-Puertos $Proyecto
$rutaLinea = Archivo $Carpeta 'linea-de-tiempo.csv'
$rutaProcesos = Archivo $Carpeta 'procesos.csv'
$rutaResumen = Archivo $Carpeta 'corrida-regimen.txt'
$inicioScript = Hora

function Evento([string]$Que, [string]$Detalle = '', [string]$Instante = '') {
    if (-not $Instante) { $Instante = Hora }
    [pscustomobject]@{ hora = $Instante; ns = [string](Ns-De-Hora $Instante); evento = $Que; detalle = $Detalle } |
        Export-Csv -LiteralPath $rutaLinea -Append -NoTypeInformation -Encoding UTF8
}

function Correr([string]$Nombre, [string]$Script, [string[]]$Argumentos, [int]$PlazoSegundos) {
    $r = Script-Con-Plazo (Join-Path $PSScriptRoot $Script) $Argumentos $PlazoSegundos (Archivo $Carpeta "proceso-$Nombre.txt")
    if ($r.vencido) { throw "$Script no terminó en $PlazoSegundos s y se detuvo (ver proceso-$Nombre.txt)" }
    if ($r.codigo -ne 0) { throw "$Script terminó con código $($r.codigo) (ver proceso-$Nombre.txt)" }
}

$procesos = New-Object System.Collections.Generic.List[object]
function Lanzar([string]$Nombre, [string]$Script, [string[]]$Argumentos, [string]$ArchivoLista) {
    $p = Start-Process powershell.exe -ArgumentList (@('-NoProfile', '-File', (Join-Path $PSScriptRoot $Script)) + $Argumentos) `
        -RedirectStandardOutput (Archivo $Carpeta "proceso-$Nombre.txt") -RedirectStandardError (Archivo $Carpeta "proceso-$Nombre-errores.txt") `
        -PassThru -WindowStyle Hidden
    [void]$p.Handle
    $procesos.Add([pscustomobject]@{ nombre = $Nombre; script = $Script; proceso = $p; lista = $ArchivoLista; lanzado = Hora })
    Evento "Lanzado $Nombre" "PID $($p.Id), $Script"
    return $p
}

function Esperar-Listas {
    $limite = (Get-Date).AddSeconds($PlazoListaSegundos)
    foreach ($x in $procesos) {
        $ruta = Join-Path $Carpeta $x.lista
        while (-not (Test-Path -LiteralPath $ruta)) {
            if ($x.proceso.HasExited) { throw "$($x.nombre) terminó antes de quedar lista (código $($x.proceso.ExitCode)); ver proceso-$($x.nombre)-errores.txt" }
            if ((Get-Date) -gt $limite) { throw "$($x.nombre) no quedó lista en $PlazoListaSegundos s" }
            Start-Sleep -Milliseconds 200
        }
        Evento "Lista $($x.nombre)" $x.lista
    }
}

# Espera hasta un instante (ns de la estación), comprobando que ningún
# observador haya terminado antes de tiempo.
function Esperar-Hasta([int64]$HastaNs, [string]$Que) {
    while ($true) {
        $resta = ($HastaNs - (Ns-De-Hora (Hora))) / 1e6
        if ($resta -le 0) { return }
        foreach ($x in $procesos) {
            if ($x.proceso.HasExited) { throw "$($x.nombre) terminó antes de tiempo durante $Que (código $($x.proceso.ExitCode))" }
        }
        Start-Sleep -Milliseconds ([int][Math]::Min(1000, [Math]::Max(20, $resta)))
    }
}

function Simuladores([string]$Verbo) {
    $r = Nativo-Con-Plazo 'docker' @('compose', '-p', $Proyecto, $Verbo, 'simulador-modbus', 'simulador-mqtt') $PlazoComposeSegundos
    if ($r.vencido) { throw "docker compose $Verbo de los simuladores no terminó en $PlazoComposeSegundos s" }
    if ($r.codigo -ne 0) { throw "docker compose $Verbo de los simuladores falló (código $($r.codigo)): $($r.salida -join ' | ')" }
}

function Esperar-Drenaje([int64]$DesdeNs, [int]$Plazo) {
    $limite = (Get-Date).AddSeconds($Plazo)
    $vacios = @{}
    do {
        foreach ($comp in 'adaptador-modbus-01', 'adaptador-mqtt-01') {
            if ($vacios.ContainsKey($comp)) { continue }
            $s = @(Consultar-Influx "SELECT pendientes FROM contadores WHERE componente='$comp' AND time > $DesdeNs ORDER BY time DESC LIMIT 1")
            if ($s.Count -gt 0 -and $s[0] -and [int64]$s[0].values[0][1] -eq 0) { $vacios[$comp] = Hora-De-Ns ([int64]$s[0].values[0][0]) }
        }
        if ($vacios.Count -eq 2) { return "modbus $($vacios['adaptador-modbus-01']), mqtt $($vacios['adaptador-mqtt-01'])" }
        Start-Sleep -Seconds 2
    } while ((Get-Date) -lt $limite)
    $null
}

function Esperar-Piso([int]$Plazo) {
    $limite = (Get-Date).AddSeconds($Plazo)
    do {
        $t = @(Leer-Jsz | Where-Object { $_.name -ceq 'TELEMETRIA' })
        if ($t.Count -eq 1 -and $null -ne $t[0].state -and $null -ne $t[0].state.last_seq) {
            $c = @($t[0].consumer_detail | Where-Object { $_.name -ceq 'persistencia' })
            if ($c.Count -eq 1 -and $null -ne $c[0].ack_floor -and $null -ne $c[0].ack_floor.stream_seq -and [int64]$c[0].ack_floor.stream_seq -ge [int64]$t[0].state.last_seq) { return "piso $($c[0].ack_floor.stream_seq), última secuencia $($t[0].state.last_seq)" }
        }
        Start-Sleep -Milliseconds 500
    } while ((Get-Date) -lt $limite)
    $null
}

function Detenidos-Ns {
    $max = $null
    foreach ($s in 'simulador-modbus', 'simulador-mqtt') {
        $c = Contenedor $Proyecto $s
        if ($c.State.Running) { throw "$s sigue corriendo después de docker compose stop" }
        $ns = Ns-De-Docker $c.State.FinishedAt
        if ($null -eq $max -or $ns -gt $max) { $max = $ns }
    }
    $max
}

function Guardar-Logs([int64]$DesdeNs) {
    $desde = [DateTimeOffset]::FromUnixTimeMilliseconds([int64][Math]::Floor([decimal]$DesdeNs / [decimal]1000000)).ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
    foreach ($s in 'persistencia', 'nucleo', 'adaptador-modbus', 'adaptador-mqtt', 'influxdb') {
        $id = (Contenedor $Proyecto $s).Id
        $log = Ejecutar-Nativo { docker logs --timestamps --since $desde $id }
        $codigo = $LASTEXITCODE
        $ruta = Archivo $Carpeta "$s-corrida.log"
        if ($codigo -ne 0) { "sin observación: docker logs falló (código $codigo)" | Set-Content -LiteralPath $ruta -Encoding UTF8; continue }
        $log | Set-Content -LiteralPath $ruta -Encoding UTF8
        if ($s -eq 'influxdb') { [void](Comprimir $ruta) }
    }
}

# Una lectura del cgroup que no observó un contenedor no corta la corrida:
# queda en cgroup-<momento>.csv y el análisis la marca.
function Leer-Cgroup([string]$Momento) {
    Correr "cgroup-$Momento" 'cgroup-recursos.ps1' @('-Carpeta', $Carpeta, '-Proyecto', $Proyecto, '-Momento', $Momento) 300
    $filasCg = @(Import-Csv -LiteralPath (Join-Path $Carpeta "cgroup-$Momento.csv") -Encoding UTF8)
    $sin = @($filasCg | Where-Object { $_.estado -cne 'observado' })
    foreach ($f in $sin) { $notas.Add("cgroup ($Momento) de $($f.servicio): $($f.estado)") }
    # Las marcas de la lectura externa delimitan el intervalo del cgroup, que
    # no coincide con la ventana nominal.
    Evento "Lectura externa del cgroup ($Momento)" "de $($filasCg[0].hora_antes) a $($filasCg[0].hora_despues); uptime $($filasCg[0].uptime_antes) a $($filasCg[0].uptime_despues); $($sin.Count) sin observación"
}

$estado = 'completa'
$notas = New-Object System.Collections.Generic.List[string]
$estadoAnalisis = ''
$medicionEfectiva = 'sin observación'
$duracionObs = $SegundosEstabilizacion + $SegundosMedicion + 120
try {
    Evento 'Inicio del orquestador' "estabilización $SegundosEstabilizacion s, medición $SegundosMedicion s, drenaje máximo $DrenajeMaximoSegundos s, observadores de $duracionObs s" $inicioScript
    foreach ($s in Contenedores $Proyecto) {
        $servicio = $s.Config.Labels.'com.docker.compose.service'
        if (-not $s.State.Running -or $s.State.Paused) { throw "El servicio $servicio del proyecto $Proyecto no está corriendo (Status=$($s.State.Status))" }
    }
    Correr 'configuracion-efectiva' 'configuracion-efectiva.ps1' @('-Carpeta', $Carpeta, '-Proyecto', $Proyecto, '-Tablero', 'cerrado') 300
    $diferencias = @(Get-Content -LiteralPath (Join-Path $Carpeta 'comprobacion.txt') -Encoding UTF8 | Where-Object { $_ -like 'DIFERENCIA*' })
    if ($diferencias.Count -gt 0) { throw "La configuración efectiva tiene $($diferencias.Count) diferencias (comprobacion.txt)" }
    Evento 'Configuración efectiva sin diferencias'
    Correr 'datos-estacion' 'datos-estacion.ps1' @('-Carpeta', $Carpeta, '-Proyecto', $Proyecto) 120

    # 2. Estado quieto.
    $orden = Hora
    Simuladores 'stop'
    Evento 'Simuladores detenidos' 'antes de la corrida' $orden
    $drenaje = Esperar-Drenaje (Detenidos-Ns) $DrenajeMaximoSegundos
    if (-not $drenaje) { throw "Los adaptadores no informaron pendientes en 0 en $DrenajeMaximoSegundos s después de detener los simuladores" }
    Evento 'Drenaje inicial de los adaptadores' $drenaje
    $piso = Esperar-Piso $DrenajeMaximoSegundos
    if (-not $piso) { throw "La persistencia no confirmó TELEMETRIA hasta la última secuencia en $DrenajeMaximoSegundos s" }
    Evento 'Piso de confirmación inicial' $piso

    # 3. Observadores.
    [void](Lanzar 'recursos' 'muestrear-recursos.ps1' @('-Carpeta', $Carpeta, '-Proyecto', $Proyecto, '-DuracionSegundos', "$duracionObs", '-IntervaloSegundos', "$IntervaloRecursosSegundos") 'recursos.csv')
    [void](Lanzar 'observar-streams' 'observar-streams.ps1' @('-Carpeta', $Carpeta, '-Proyecto', $Proyecto, '-DuracionSegundos', "$duracionObs", '-IntervaloSegundos', '10') 'streams.csv')
    Esperar-Listas

    # 4. Fuentes en marcha y estabilización.
    $orden = Hora
    Simuladores 'start'
    Evento 'Simuladores arrancados' 'empieza la estabilización' $orden
    $arranqueNs = Ns-De-Hora $orden
    Esperar-Hasta ($arranqueNs + [int64]$SegundosEstabilizacion * 1000000000) 'la estabilización'

    # 5 y 6. Ventana de medición.
    $marcaInicio = Hora
    Evento 'Inicio de la medición' "$SegundosMedicion s pedidos" $marcaInicio
    Leer-Cgroup 'inicio'
    Esperar-Hasta ((Ns-De-Hora $marcaInicio) + [int64]$SegundosMedicion * 1000000000) 'la medición'
    $marcaFin = Hora
    Evento 'Fin de la medición' '' $marcaFin
    $medicionEfectiva = "$(Texto-Real ([Math]::Round(((Ns-De-Hora $marcaFin) - (Ns-De-Hora $marcaInicio)) / 1e9, 3))) s"
    Leer-Cgroup 'fin'

    # 7. Fuentes quietas otra vez y drenaje, fuera de la ventana.
    $orden = Hora
    Simuladores 'stop'
    Evento 'Simuladores detenidos' 'al final de la corrida' $orden
    $drenaje = Esperar-Drenaje (Detenidos-Ns) $DrenajeMaximoSegundos
    if ($drenaje) { Evento 'Drenaje final de los adaptadores' $drenaje }
    else { $notas.Add("drenaje final: los adaptadores no informaron pendientes en 0 en $DrenajeMaximoSegundos s"); Evento 'Drenaje final sin observar' "plazo $DrenajeMaximoSegundos s" }
    $limite = (Get-Date).AddSeconds($duracionObs + 300)
    foreach ($x in $procesos) {
        while (-not $x.proceso.HasExited) {
            if ((Get-Date) -gt $limite) { throw "$($x.nombre) no terminó dentro del plazo" }
            Start-Sleep -Seconds 1
        }
        Evento "Terminó $($x.nombre)" "código $($x.proceso.ExitCode)"
        if ($x.proceso.ExitCode -ne 0) { $notas.Add("$($x.nombre) terminó con código $($x.proceso.ExitCode)") }
    }
    $cob = Join-Path $Carpeta 'cobertura-oom.txt'
    if (Test-Path -LiteralPath $cob) { $l = (Get-Content -LiteralPath $cob -Encoding UTF8) -join ' '; if ($l -notlike 'cobertura OOM completa*') { $notas.Add($l) } }
    else { $notas.Add('falta cobertura-oom.txt') }

    # 8. Logs, extracción y análisis.
    Guardar-Logs $arranqueNs
    Evento 'Logs de la corrida guardados'
    Correr 'extraer-regimen' 'extraer-regimen.ps1' @('-Carpeta', $Carpeta, '-Proyecto', $Proyecto) 600
    Evento 'Métricas extraídas de InfluxDB'
    Correr 'analizar-regimen' 'analizar-regimen.ps1' @('-Carpeta', $Carpeta) 600
    $estadoAnalisis = @(Get-Content -LiteralPath (Join-Path $Carpeta 'regimen.txt') -Encoding UTF8 | Where-Object { $_.StartsWith('estado: ') })[0]
    Evento 'Análisis del régimen' $estadoAnalisis
    if ($estadoAnalisis -cne 'estado: observado') { $estado = "INCONCLUSO: análisis $estadoAnalisis" }
}
catch {
    $estado = "no sirve: $($_.Exception.Message)"
    Evento 'Corrida interrumpida' $_.Exception.Message
    foreach ($x in $procesos) {
        if (-not $x.proceso.HasExited) {
            Stop-Process -Id $x.proceso.Id -Force -ErrorAction SilentlyContinue
            Evento "Detenido $($x.nombre)" "PID $($x.proceso.Id)"
        }
    }
}
finally {
    @($procesos | ForEach-Object {
        $codigo = ''
        if ($_.proceso.HasExited) { $codigo = [string]$_.proceso.ExitCode }
        [pscustomobject]@{ nombre = $_.nombre; script = $_.script; pid = $_.proceso.Id; lanzado = $_.lanzado; codigo = $codigo }
    }) | Export-Csv -LiteralPath $rutaProcesos -NoTypeInformation -Encoding UTF8
    $revision = (Ejecutar-Nativo { git -C $PSScriptRoot rev-parse HEAD }) -join ''
    $cambios = @(Ejecutar-Nativo { git -C $PSScriptRoot status --porcelain } | Where-Object { $_ }).Count
    $resultado = $estado
    if ($estado -eq 'completa' -and $notas.Count -gt 0) { $resultado = 'completa, con observaciones' }
    $resumen = @(
        "proyecto: $Proyecto"
        "estabilización: $SegundosEstabilizacion s pedidos, desde el arranque de los simuladores"
        "medición: $SegundosMedicion s pedidos; efectiva $medicionEfectiva (de la marca de inicio a la de fin)"
        "recursos: una toma de docker stats cada $IntervaloRecursosSegundos s más lo que tarda la toma"
        "revision: $revision (archivos con cambios sin commit: $cambios)"
        "inicio: $inicioScript"
        "fin: $(Hora)"
        "resultado: $resultado"
    ) + @($notas | ForEach-Object { "observación: $_" })
    $resumen | Set-Content -LiteralPath $rutaResumen -Encoding UTF8
    $resumen
}
if ($estado.StartsWith('INCONCLUSO')) { exit 2 }
if ($estado -ne 'completa') { exit 1 }
