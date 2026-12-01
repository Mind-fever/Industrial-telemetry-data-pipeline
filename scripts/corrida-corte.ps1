# Corrida completa de un ensayo de A12: corte de InfluxDB con las dos fuentes
# activas, recuperación y cierre. Los ensayos se limitan a "fallas lógicas y
# cortes temporales del servicio de base de datos" (anteproyecto, VIII.A).
#
# Conjunto cerrado: la corrida arranca y termina con las fuentes quietas, así
# todo lo que entra en la ventana está capturado y todo punto de la ventana
# tiene que ser una identidad esperada.
#   1. Configuración efectiva (configuracion-efectiva.ps1 -Tablero cerrado; las
#      aperturas para las capturas las registra registrar-tablero.ps1).
#   2. Se detienen simulador-modbus y simulador-mqtt y se espera el drenaje:
#      una muestra de cada adaptador con pendientes en 0 y el piso de
#      confirmación en la última secuencia.
#   3. Se lanzan las capturas y los observadores y se espera el archivo de
#      lista de cada uno: núcleo (capturar-red), broker (capturar-mqtt), bus
#      de métricas (capturar-metricas), /jsz (observar-streams), recursos y
#      OOM (muestrear-recursos) y, con -CapturarModbus, la red del adaptador
#      Modbus (capturar-red -Servicio adaptador-modbus). Con todo listo y las
#      fuentes quietas empieza la ventana de la corrida.
#   4. Contadores base (contadores.ps1 -Momento inicio) y recién ahí se
#      arrancan los simuladores.
#   5. -SegundosAntes de operación normal, corte (cortar-base.ps1), -SegundosCorte
#      de corte y restablecimiento con sus hitos (hitos-corte.ps1).
#   6. -SegundosDespues contados desde la orden de restablecimiento, y se
#      detienen los simuladores. Las capturas siguen hasta el drenaje, con
#      plazo máximo -DrenajeMaximoSegundos.
#   7. Se espera que terminen las capturas, se guardan los logs de la corrida,
#      y corren contadores.ps1 -Momento fin, porcentaje-persistido.ps1,
#      analizar-corte.ps1 y metricas-del-corte.ps1.
#
# Cada espera tiene plazo máximo. Los procesos en paralelo se lanzan con
# Start-Process -PassThru y se detienen por su PID, nunca por el texto de la
# línea de comandos. Si algo falla, se detienen los procesos lanzados, se
# restablece InfluxDB si quedó cortada (y se registra: esa corrida no sirve) y
# el script termina con código 1.
#
# Si una captura de red termina con la decodificación pendiente (tshark falló,
# por ejemplo porque Docker lo detuvo por falta de memoria), la corrida no se
# corta: el pcap quedó guardado. Se guarda el cierre (guardar-cierre.ps1), no
# se corren porcentaje-persistido ni analizar-corte, el resultado queda
# "INCONCLUSO: decodificación pendiente" y
# el script termina con código 2. Se completa con el ensayo detenido
# (scripts/README.md, A12, paso 1).
#
# Las capturas duran lo mismo, fijado al lanzarlas: antes + corte + el mayor
# entre después y el plazo de los hitos + drenaje + márgenes. Al final se
# comprueba que el drenaje se observó antes de que terminara cada captura.
#
# Archivos propios: linea-de-tiempo.csv (cada paso, con hora y nanosegundos),
# procesos.csv (cada proceso lanzado, con su PID y su código), los logs
# <servicio>-corrida.log de la ventana (el de InfluxDB, comprimido), la salida
# de cada script en proceso-<nombre>.txt y corrida-corte.txt (el resumen).
#
#   .\scripts\corrida-corte.ps1 -Carpeta $c -Proyecto ensayo-a12 -Modo detener -SegundosCorte 3600
param(
    [Parameter(Mandatory)] [string]$Carpeta,
    [Parameter(Mandatory)] [string]$Proyecto,
    [Parameter(Mandatory)] [ValidateSet('detener', 'pausar')] [string]$Modo,
    [Parameter(Mandatory)] [ValidateRange(10, 14400)] [int]$SegundosCorte,
    [int]$SegundosAntes = 120,
    [int]$SegundosDespues = 300,
    [int]$DrenajeMaximoSegundos = 180,
    [int]$PlazoHitosSegundos = 300,
    [int]$PlazoListaSegundos = 90,
    [switch]$CapturarModbus,
    # Capacidad esperada de TELEMETRIA para configuracion-efectiva.ps1 (en la
    # saturación controlada se reduce al levantar el proyecto).
    [long]$TelemetriaMaxBytes = 67108864,
    # Límite de memoria de tshark para las capturas de red (capturar-red.ps1).
    [ValidatePattern('\A\d+[mg]\z')] [string]$LimiteTshark = '1g',
    # Plazo de cada docker compose del orquestador (simuladores, corte,
    # restablecimiento de emergencia).
    [int]$PlazoComposeSegundos = 120
)
. $PSScriptRoot\comun.ps1
Comprobar-Carpeta $Carpeta
$Carpeta = (Resolve-Path -LiteralPath $Carpeta).Path
Comprobar-Puertos $Proyecto
$rutaLinea = Archivo $Carpeta 'linea-de-tiempo.csv'
$rutaProcesos = Archivo $Carpeta 'procesos.csv'
$rutaResumen = Archivo $Carpeta 'corrida-corte.txt'
$inicioScript = Hora

function Evento([string]$Que, [string]$Detalle = '', [string]$Instante = '') {
    if (-not $Instante) { $Instante = Hora }
    [pscustomobject]@{ hora = $Instante; ns = [string](Ns-De-Hora $Instante); evento = $Que; detalle = $Detalle } |
        Export-Csv -LiteralPath $rutaLinea -Append -NoTypeInformation -Encoding UTF8
}

# Corre otro script de esta carpeta, con un plazo máximo, y espera que
# termine bien. Su salida queda en proceso-<nombre>.txt. Si vence el plazo, lo
# termina por su PID y corta la corrida: el finally restablece la base si
# quedó cortada.
function Correr([string]$Nombre, [string]$Script, [string[]]$Argumentos, [int]$PlazoSegundos) {
    $r = Script-Con-Plazo (Join-Path $PSScriptRoot $Script) $Argumentos $PlazoSegundos (Archivo $Carpeta "proceso-$Nombre.txt")
    if ($r.vencido) { throw "$Script no terminó en $PlazoSegundos s y se detuvo (ver proceso-$Nombre.txt)" }
    if ($r.codigo -ne 0) { throw "$Script terminó con código $($r.codigo) (ver proceso-$Nombre.txt)" }
}

# Lanza un script en paralelo. Leer Handle hace falta para que ExitCode tenga
# el código al terminar (en PowerShell 5.1 queda vacío si no). La función no
# escribe nada en la salida: devuelve solo el proceso.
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

# Espera el archivo de lista de cada proceso lanzado, con plazo.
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

# Espera N segundos comprobando que ningún proceso lanzado haya terminado
# antes de tiempo.
function Esperar([double]$Segundos, [string]$Que) {
    $fin = (Get-Date).AddSeconds($Segundos)
    while ((Get-Date) -lt $fin) {
        foreach ($x in $procesos) {
            if ($x.proceso.HasExited) { throw "$($x.nombre) terminó antes de tiempo durante $Que (código $($x.proceso.ExitCode))" }
        }
        Start-Sleep -Milliseconds ([Math]::Min(1000, [Math]::Max(50, ($fin - (Get-Date)).TotalMilliseconds)))
    }
}

function Simuladores([string]$Verbo) {
    $r = Nativo-Con-Plazo 'docker' @('compose', '-p', $Proyecto, $Verbo, 'simulador-modbus', 'simulador-mqtt') $PlazoComposeSegundos
    if ($r.vencido) { throw "docker compose $Verbo de los simuladores no terminó en $PlazoComposeSegundos s" }
    if ($r.codigo -ne 0) { throw "docker compose $Verbo de los simuladores falló (código $($r.codigo)): $($r.salida -join ' | ')" }
}

# Drenaje: una muestra de cada adaptador posterior a DesdeNs con pendientes en
# 0. Devuelve la hora en que se observó, o $null si venció el plazo.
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

# Piso de confirmación de persistencia en la última secuencia de TELEMETRIA.
function Esperar-Piso([int]$Plazo) {
    $limite = (Get-Date).AddSeconds($Plazo)
    do {
        $t = @(Leer-Jsz | Where-Object { $_.name -ceq 'TELEMETRIA' })
        # Sin state.last_seq o sin ack_floor.stream_seq no hay piso que
        # comparar: un [int64] de un campo ausente daría 0.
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

$cortada = $false
$estado = 'completa'
$notas = New-Object System.Collections.Generic.List[string]
$duracion = $SegundosAntes + $SegundosCorte + [Math]::Max($SegundosDespues, $PlazoHitosSegundos) + $DrenajeMaximoSegundos + 120
try {
    Evento 'Inicio del orquestador' "modo $Modo, corte $SegundosCorte s, antes $SegundosAntes s, después $SegundosDespues s, drenaje máximo $DrenajeMaximoSegundos s, capturas de $duracion s" $inicioScript
    foreach ($s in Contenedores $Proyecto) {
        $servicio = $s.Config.Labels.'com.docker.compose.service'
        if (-not $s.State.Running -or $s.State.Paused) { throw "El servicio $servicio del proyecto $Proyecto no está corriendo (Status=$($s.State.Status))" }
        if ($servicio -like 'adaptador-*') {
            $buffer = @($s.Config.Env | Where-Object { $_.StartsWith('CAPACIDAD_BUFFER=') })
            Evento "Configuración de $servicio" ($buffer -join ' ')
        }
    }
    Correr 'configuracion-efectiva' 'configuracion-efectiva.ps1' @('-Carpeta', $Carpeta, '-Proyecto', $Proyecto, '-Tablero', 'cerrado', '-TelemetriaMaxBytes', "$TelemetriaMaxBytes") 300
    $diferencias = @(Get-Content -LiteralPath (Join-Path $Carpeta 'comprobacion.txt') -Encoding UTF8 | Where-Object { $_ -like 'DIFERENCIA*' })
    if ($diferencias.Count -gt 0) { throw "La configuración efectiva tiene $($diferencias.Count) diferencias (comprobacion.txt)" }
    Evento 'Configuración efectiva sin diferencias'

    # 2. Fuentes quietas y drenaje antes de empezar.
    $orden = Hora
    Simuladores 'stop'
    Evento 'Simuladores detenidos' 'antes de la corrida' $orden
    $detenidos = Detenidos-Ns
    $drenaje = Esperar-Drenaje $detenidos $DrenajeMaximoSegundos
    if (-not $drenaje) { throw "Los adaptadores no informaron pendientes en 0 en $DrenajeMaximoSegundos s después de detener los simuladores" }
    Evento 'Drenaje inicial de los adaptadores' $drenaje
    $piso = Esperar-Piso $DrenajeMaximoSegundos
    if (-not $piso) { throw "La persistencia no confirmó TELEMETRIA hasta la última secuencia en $DrenajeMaximoSegundos s" }
    Evento 'Piso de confirmación inicial' $piso

    # 3. Capturas y observadores.
    $d = "$duracion"
    $finCapturas = (Get-Date).AddSeconds($duracion)
    [void](Lanzar 'captura-nucleo' 'capturar-red.ps1' @('-Carpeta', $Carpeta, '-Proyecto', $Proyecto, '-Servicio', 'nucleo', '-DuracionSegundos', $d, '-LimiteTshark', $LimiteTshark) 'captura-nucleo-lista.txt')
    [void](Lanzar 'captura-mqtt' 'capturar-mqtt.ps1' @('-Carpeta', $Carpeta, '-Proyecto', $Proyecto, '-DuracionSegundos', $d) 'mqtt-broker-lista.txt')
    [void](Lanzar 'captura-metricas' 'capturar-metricas.ps1' @('-Carpeta', $Carpeta, '-Proyecto', $Proyecto, '-DuracionSegundos', $d) 'metricas-bus-lista.txt')
    if ($CapturarModbus) {
        [void](Lanzar 'captura-modbus' 'capturar-red.ps1' @('-Carpeta', $Carpeta, '-Proyecto', $Proyecto, '-Servicio', 'adaptador-modbus', '-DuracionSegundos', $d, '-LimiteTshark', $LimiteTshark) 'captura-adaptador-modbus-lista.txt')
    }
    [void](Lanzar 'observar-streams' 'observar-streams.ps1' @('-Carpeta', $Carpeta, '-Proyecto', $Proyecto, '-DuracionSegundos', $d, '-IntervaloSegundos', '5') 'streams.csv')
    [void](Lanzar 'recursos' 'muestrear-recursos.ps1' @('-Carpeta', $Carpeta, '-Proyecto', $Proyecto, '-DuracionSegundos', $d, '-IntervaloSegundos', '10') 'recursos.csv')
    Esperar-Listas
    # La ventana empieza con todas las capturas listas y las fuentes quietas:
    # todo lo que se genere desde acá queda capturado.
    Evento 'Inicio de la ventana' 'todas las capturas y observadores listos, simuladores detenidos'

    # 4. Contadores base y fuentes en marcha.
    Correr 'contadores-inicio' 'contadores.ps1' @('-Carpeta', $Carpeta, '-Proyecto', $Proyecto, '-Momento', 'inicio') 120
    $orden = Hora
    Simuladores 'start'
    Evento 'Simuladores arrancados' '' $orden

    # 5. Operación normal, corte y restablecimiento.
    Esperar $SegundosAntes 'la operación normal'
    $cortada = $true
    Correr 'cortar-base' 'cortar-base.ps1' @('-Carpeta', $Carpeta, '-Proyecto', $Proyecto, '-Modo', $Modo) ($PlazoComposeSegundos + 60)
    Evento 'Corte en curso' (Fila-Unica (Join-Path $Carpeta 'corte.csv') 'paso' 'Estado observado').detalle
    Esperar $SegundosCorte 'el corte'
    Correr 'hitos' 'hitos-corte.ps1' @('-Carpeta', $Carpeta, '-Proyecto', $Proyecto, '-Modo', $Modo, '-PlazoSegundos', "$PlazoHitosSegundos") ($PlazoHitosSegundos + $PlazoComposeSegundos + 120)
    $ordenRest = Ns-De-Hora (Fila-Unica (Join-Path $Carpeta 'hitos.csv') 'hito' 'Orden de restablecimiento').instante
    Evento 'Hitos registrados' 'hitos.txt'
    foreach ($l in @(Get-Content -LiteralPath (Join-Path $Carpeta 'hitos.txt') -Encoding UTF8 | Where-Object { $_ -like '*sin observación*' -or $_ -like '*no alcanzó*' -or $_ -like '*no respondió*' })) { $notas.Add("hitos: $l") }

    # 6. Después del restablecimiento y fuentes quietas otra vez.
    $resta = ($ordenRest + [int64]$SegundosDespues * 1000000000 - (Ns-De-Hora (Hora))) / 1e9
    if ($resta -gt 0) { Esperar $resta 'la operación posterior' }
    $orden = Hora
    Simuladores 'stop'
    Evento 'Simuladores detenidos' 'al final de la corrida' $orden
    $detenidosFin = Detenidos-Ns
    $drenaje = Esperar-Drenaje $detenidosFin $DrenajeMaximoSegundos
    if ($drenaje) { Evento 'Drenaje final de los adaptadores' $drenaje }
    else { $notas.Add("drenaje final: los adaptadores no informaron pendientes en 0 en $DrenajeMaximoSegundos s"); Evento 'Drenaje final sin observar' "plazo $DrenajeMaximoSegundos s" }
    $horaDrenaje = Get-Date
    if ($horaDrenaje -gt $finCapturas) { $notas.Add('el drenaje terminó cerca o después del fin previsto de las capturas: revisar el fin de cada captura') }

    # 7. Fin de las capturas, logs y análisis.
    $limite = $finCapturas.AddSeconds(900)
    foreach ($x in $procesos) {
        while (-not $x.proceso.HasExited) {
            if ((Get-Date) -gt $limite) { throw "$($x.nombre) no terminó dentro del plazo (fin previsto de las capturas más 900 s)" }
            Start-Sleep -Seconds 1
        }
        Evento "Terminó $($x.nombre)" "código $($x.proceso.ExitCode)"
        if ($x.proceso.ExitCode -ne 0) { $notas.Add("$($x.nombre) terminó con código $($x.proceso.ExitCode)") }
    }
    foreach ($info in 'captura-nucleo.txt', 'mqtt-broker-info.txt', 'metricas-bus-info.txt', 'captura-adaptador-modbus.txt') {
        $ruta = Join-Path $Carpeta $info
        if (-not (Test-Path -LiteralPath $ruta)) { continue }
        foreach ($l in @(Get-Content -LiteralPath $ruta -Encoding UTF8 | Where-Object { $_.StartsWith('completa: ') -or $_.StartsWith('fin: ') })) {
            if ($l.StartsWith('completa: ') -and $l -cne 'completa: si') { $notas.Add("${info}: $l") }
            if ($l.StartsWith('fin: ') -and (Ns-De-Hora $l.Substring(5)) -lt (Ns-De-Hora $horaDrenaje.ToString('yyyy-MM-ddTHH:mm:ss.fffzzz'))) { $notas.Add("${info}: la captura terminó antes de observar el drenaje") }
        }
    }
    # Una decodificación pendiente (tshark falló, por ejemplo por falta de
    # memoria) no corta la corrida: el pcap quedó guardado. porcentaje y
    # analizar-corte necesitan las lecturas, así que se corren después de
    # decodificar con el ensayo detenido (scripts/README.md).
    $pendientes = @()
    foreach ($info in 'captura-nucleo.txt', 'captura-adaptador-modbus.txt') {
        $ruta = Join-Path $Carpeta $info
        if (-not (Test-Path -LiteralPath $ruta)) { continue }
        $l = @(Get-Content -LiteralPath $ruta -Encoding UTF8 | Where-Object { $_.StartsWith('decodificacion: pendiente') })
        if ($l.Count -gt 0) { $pendientes += $info; $notas.Add("${info}: $($l[0])"); Evento 'Decodificación pendiente' $info }
    }
    # Capturas obligatorias: sin el informe de una (por ejemplo, si falló su
    # docker cp), o sin sus datos, no se calcula el porcentaje. Nunca se toma
    # MQTT de la entrada del núcleo ni se calcula un total con una sola fuente
    # (revisión de Codex del paso 1 de A12).
    $obligatorias = [ordered]@{ 'captura-nucleo.txt' = 'lecturas-nucleo.csv'; 'mqtt-broker-info.txt' = 'mqtt-broker.txt'; 'metricas-bus-info.txt' = 'metricas-bus.txt' }
    if ($CapturarModbus) { $obligatorias['captura-adaptador-modbus.txt'] = 'registros-modbus.csv' }
    $faltan = @()
    foreach ($info in $obligatorias.Keys) {
        if (-not (Test-Path -LiteralPath (Join-Path $Carpeta $info))) { $faltan += "falta el informe $info"; continue }
        $datos = $obligatorias[$info]
        if ($pendientes -contains $info) { continue }
        if (-not (Test-Path -LiteralPath (Join-Path $Carpeta $datos))) { $faltan += "falta $datos (captura de $info)" }
    }
    foreach ($f in $faltan) { $notas.Add("captura obligatoria: $f"); Evento 'Captura obligatoria ausente' $f }
    Guardar-Logs $detenidos
    Evento 'Logs de la corrida guardados'
    Correr 'contadores-fin' 'contadores.ps1' @('-Carpeta', $Carpeta, '-Proyecto', $Proyecto, '-Momento', 'fin') 120
    # El cierre se observa una vez, con el ensayo todavía levantado, y se
    # guarda: lo usa el porcentaje (-CierreGuardado), ahora o después de una
    # decodificación pendiente, y su hora fija el fin de la ventana del
    # análisis.
    Correr 'guardar-cierre' 'guardar-cierre.ps1' @('-Carpeta', $Carpeta, '-Proyecto', $Proyecto) 300
    Evento 'Cierre guardado' ((@(Get-Content -LiteralPath (Join-Path $Carpeta 'cierre-guardado.txt') -Encoding UTF8 | Where-Object { $_.StartsWith('cierre: ') -or $_.StartsWith('objetivo: ') })) -join '; ')
    $resumenes = @()
    if ($pendientes.Count -eq 0 -and $faltan.Count -eq 0) {
        Correr 'porcentaje' 'porcentaje-persistido.ps1' @('-Carpeta', $Carpeta, '-Proyecto', $Proyecto, '-CierreGuardado', 'cierre-guardado.csv', '-FuentesEsperadas', 'modbus-01,mqtt-01') 3600
        Evento 'Porcentaje calculado'
        Correr 'analizar-corte' 'analizar-corte.ps1' @('-Carpeta', $Carpeta, '-Proyecto', $Proyecto) 3600
        Evento 'Análisis del corte'
        $resumenes += @('porcentaje.txt', 'analisis-corte.txt')
    }
    if ((Test-Path -LiteralPath (Join-Path $Carpeta 'metricas-bus-info.txt')) -and (Test-Path -LiteralPath (Join-Path $Carpeta 'metricas-bus.txt'))) {
        Correr 'metricas-del-corte' 'metricas-del-corte.ps1' @('-Carpeta', $Carpeta, '-Proyecto', $Proyecto) 1800
        Evento 'Métricas del corte'
        $resumenes += 'metricas-corte.txt'
    }
    $motivos = @()
    if ($pendientes.Count -gt 0) { $motivos += "decodificación pendiente de $($pendientes -join ', ')" }
    $motivos += $faltan
    if ($motivos.Count -gt 0) { $estado = "INCONCLUSO: $($motivos -join '; '); porcentaje y análisis del corte sin calcular" }
    foreach ($archivo in $resumenes) {
        $l = @(Get-Content -LiteralPath (Join-Path $Carpeta $archivo) -Encoding UTF8 | Where-Object { $_.StartsWith('estado: ') })[0]
        if ($l -cne 'estado: observado') { $notas.Add("${archivo}: $l") }
    }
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
    # Restos de los contenedores de captura (los scripts detenidos por PID no
    # llegan a su finally).
    foreach ($n in "a11-captura-$Proyecto-nucleo", "a11-captura-$Proyecto-adaptador-modbus", "a12-metricas-$Proyecto") {
        Ejecutar-Nativo { docker rm -f $n } | Out-Null
    }
}
finally {
    # La base nunca queda cortada: si se cortó, se mira el contenedor y, si
    # sigue detenida o en pausa (por ejemplo, porque hitos-corte se colgó y se
    # detuvo por plazo), se restablece. Corre también si el script se corta
    # con Ctrl+C, que no pasa por el catch.
    if ($cortada) {
        try {
            $emergencia = Restablecer-Si-Cortada $Proyecto $Modo $PlazoComposeSegundos
            if ($emergencia) {
                Evento 'Restablecimiento de emergencia' "$emergencia; esta corrida no sirve"
                if ($estado -eq 'completa' -or $estado.StartsWith('INCONCLUSO')) { $estado = "no sirve: la base seguía cortada al terminar ($emergencia)" }
            }
        } catch { Evento 'Restablecimiento de emergencia fallido' $_.Exception.Message; $estado = "no sirve: restablecimiento de emergencia fallido ($($_.Exception.Message))" }
    }
    @($procesos | ForEach-Object {
        $codigo = ''
        if ($_.proceso.HasExited) { $codigo = [string]$_.proceso.ExitCode }
        [pscustomobject]@{ nombre = $_.nombre; script = $_.script; pid = $_.proceso.Id; lanzado = $_.lanzado; codigo = $codigo }
    }) | Export-Csv -LiteralPath $rutaProcesos -NoTypeInformation -Encoding UTF8
    # Duración efectiva del corte: de la orden del corte a la orden de
    # restablecimiento. Es mayor que la pedida por lo que tardan los comandos
    # y los scripts entre las dos órdenes.
    $efectivo = 'sin observación'
    try {
        $c0 = [int64](Fila-Unica (Join-Path $Carpeta 'corte.csv') 'paso' 'Orden del corte').instante_ns
        $c1 = Ns-De-Hora (Fila-Unica (Join-Path $Carpeta 'hitos.csv') 'hito' 'Orden de restablecimiento').instante
        $efectivo = "$(Texto-Real ([Math]::Round(($c1 - $c0) / 1e9, 1))) s (de la orden del corte a la orden de restablecimiento)"
    } catch { }
    $revision = (Ejecutar-Nativo { git -C $PSScriptRoot rev-parse HEAD }) -join ''
    $cambios = @(Ejecutar-Nativo { git -C $PSScriptRoot status --porcelain } | Where-Object { $_ }).Count
    $resultado = $estado
    if ($estado -eq 'completa' -and $notas.Count -gt 0) { $resultado = 'completa, con observaciones' }
    $resumen = @(
        "proyecto: $Proyecto"
        "modo: $Modo"
        "corte: pedido $SegundosCorte s; efectivo $efectivo; antes $SegundosAntes s; después $SegundosDespues s desde la orden de restablecimiento; drenaje máximo $DrenajeMaximoSegundos s"
        "capturas: $duracion s cada una$(if ($CapturarModbus) { ', con la red del adaptador Modbus' })"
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
