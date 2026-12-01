# Pruebas de las herramientas de A12, antes de usarlas en un ensayo. No
# levanta el middleware ni un proyecto de ensayo.
#
#   funciones:    sin contenedores (Leer-Bloque-Modbus, Incremento).
#   contenedores: NATS e InfluxDB levantados con el docker-compose.yml del
#                 repositorio en el proyecto descartable prueba-a12-herramientas
#                 (docker compose stop, pause, start y unpause solo actúan sobre
#                 contenedores que creó Compose), y contenedores de juguete con
#                 las etiquetas de Compose para lo demás: una "persistencia" que
#                 imita las líneas del log de la real, un simulador y un
#                 adaptador Modbus hechos con nc y un publicador de métricas.
#                 Los datos de cada caso son inventados y lo dicen.
#   orquestador:  corrida-corte.ps1 con el stack real en el proyecto
#                 descartable prueba-a12-orquestador-125 y -LimiteTshark 1m:
#                 docker run de tshark falla con 125 de forma determinista.
#                 Tarda unos 8 minutos más la construcción de las imágenes.
#   escala:       el tamaño de una corrida de 60 min (unas 240.000 lecturas):
#                 memoria pico y tiempo de tshark con -2, tiempo y memoria de
#                 PowerShell al decodificar, al calcular el porcentaje y al
#                 analizar el corte, y tamaño de las respuestas crudas de
#                 InfluxDB. Solo se corre pidiéndola.
#
# Escribe resultados.txt (una línea PASA o FALLA por caso; en escala, una
# línea MIDE por medición) y termina con código 1 si alguno falla. Necesita
# los puertos 8086 y 8222 libres y se corre desde la raíz del repositorio
# (los scripts llaman a docker compose con el docker-compose.yml de ahí).
#
#   $c = .\scripts\nueva-corrida.ps1 -Base docs\validation\resilience-tests -Escenario prueba-herramientas
#   .\scripts\probar-herramientas-a12.ps1 -Carpeta $c
#   $e = .\scripts\nueva-corrida.ps1 -Base docs\validation\resilience-tests -Escenario prueba-escala
#   .\scripts\probar-herramientas-a12.ps1 -Carpeta $e -Parte escala
param(
    [Parameter(Mandatory)] [string]$Carpeta,
    [ValidateSet('todo', 'funciones', 'contenedores', 'orquestador', 'escala')] [string]$Parte = 'todo',
    [int]$LecturasEscala = 240000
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
function Empieza($Obtenido, [string]$Esperado, [string]$Que) {
    if (-not "$Obtenido".StartsWith($Esperado, [StringComparison]::Ordinal)) { throw "${Que}: se obtuvo '$Obtenido', se esperaba que empezara con '$Esperado'" }
}
function Contiene($Obtenido, [string]$Esperado, [string]$Que) {
    if ("$Obtenido".IndexOf($Esperado, [StringComparison]::Ordinal) -lt 0) { throw "${Que}: se obtuvo '$Obtenido', se esperaba que contuviera '$Esperado'" }
}
function Falla-Con([scriptblock]$Cuerpo, [string]$Fragmento) {
    $fallo = $null
    try { [void](& $Cuerpo) } catch { $fallo = $_.Exception.Message }
    if ($null -eq $fallo) { throw "no falló (se esperaba: $Fragmento)" }
    if ($fallo -notlike "*$Fragmento*") { throw "falló por otro motivo: $fallo" }
}
function Linea([string]$Ruta, [string]$Prefijo) {
    $l = @(Get-Content -LiteralPath $Ruta -Encoding UTF8 | Where-Object { $_.StartsWith($Prefijo) })
    if ($l.Count -ne 1) { throw "$Ruta no tiene una línea '$Prefijo'" }
    $l[0]
}
function Escribir([string]$Ruta, [string]$Texto) {
    [IO.File]::WriteAllText($Ruta, $Texto.Replace("`r`n", "`n"), (New-Object Text.UTF8Encoding($false)))
}
function Subcarpeta([string]$Nombre) {
    $r = Join-Path $Carpeta $Nombre
    if (Test-Path -LiteralPath $r) { throw "$r ya existe" }
    (New-Item -ItemType Directory -Path $r).FullName
}
# Corre otro script en un PowerShell aparte, como en un ensayo. Su salida
# queda en salida-<nombre>.txt de la subcarpeta; devuelve el código.
function Correr([string]$Sub, [string]$Nombre, [string]$Script, [string[]]$Argumentos) {
    $salida = Ejecutar-Nativo { powershell.exe -NoProfile -File (Join-Path $PSScriptRoot $Script) @Argumentos }
    $codigo = $LASTEXITCODE
    Escribir (Join-Path $Sub "salida-$Nombre.txt") (($salida -join "`n") + "`n")
    $codigo
}
# Lee un archivo que otro proceso puede tener abierto (la salida redirigida de
# Start-Process queda abierta un momento después de que el proceso termina).
function Leer-Compartido([string]$Ruta) {
    $fs = New-Object IO.FileStream($Ruta, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
    try { (New-Object IO.StreamReader($fs, [Text.Encoding]::UTF8)).ReadToEnd() } finally { $fs.Dispose() }
}
function Salida([string]$Sub, [string]$Nombre) { [IO.File]::ReadAllText((Join-Path $Sub "salida-$Nombre.txt"), [Text.Encoding]::UTF8) }
function Ns-Ahora { [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() * 1000000 }
function Csv([string]$Ruta, $Filas) { $Filas | Export-Csv -LiteralPath $Ruta -NoTypeInformation -Encoding UTF8 }

# ---------------------------------------------------------------------------
if ($Parte -eq 'todo' -or $Parte -eq 'funciones') {
    Prueba 'Leer-Bloque-Modbus con la configuración del repositorio: bloque de 40 registros desde 0 y 30 variables' {
        $b = Leer-Bloque-Modbus (Join-Path $PSScriptRoot '..\config\adaptadores\modbus-01.yaml')
        Igual "$($b.inicio) $($b.cantidad) $($b.variables)" '0 40 30' 'bloque'
    }
    Prueba 'Leer-Bloque-Modbus corta ante una línea que no espera' {
        $r = Join-Path $Carpeta 'modbus-mal.yaml'
        Escribir $r "fuente: modbus-01`nregistros:`n  - {direccion: 0, tipo: float32}`n"
        Falla-Con { Leer-Bloque-Modbus $r } 'línea 3: formato no esperado'
    }
    $i = Nuevo-Diccionario; $f = Nuevo-Diccionario
    $i['nucleo|'] = Nuevo-Diccionario; $i['nucleo|']['arranque'] = '17'; $i['nucleo|']['rechazadas'] = '3'
    $f['nucleo|'] = Nuevo-Diccionario; $f['nucleo|']['arranque'] = '17'; $f['nucleo|']['rechazadas'] = '8'
    $i['otro|'] = Nuevo-Diccionario; $i['otro|']['arranque'] = '17'; $i['otro|']['descartadas'] = '3'
    $f['otro|'] = Nuevo-Diccionario; $f['otro|']['arranque'] = '18'; $f['otro|']['descartadas'] = '0'
    Prueba 'Incremento: mismo arranque da la diferencia; reinicio, componente o campo faltante dan sin observación' {
        $r = Incremento $i $f 'nucleo|' 'rechazadas'
        Igual "$($r.observado) $($r.valor)" 'True 5' 'mismo arranque'
        Igual (Incremento $i $f 'otro|' 'descartadas').nota 'sin observación: otro| se reinició entre las dos tomas' 'reinicio'
        Igual (Incremento $i $f 'falta|' 'x').nota 'sin observación: falta| no tiene muestra al inicio' 'sin componente'
        Igual (Incremento $i $f 'nucleo|' 'duplicadas').nota 'sin observación: falta duplicadas de nucleo| al inicio' 'sin campo'
    }
    # Observar-Cierre con /jsz inventado: sin simuladores ni adaptadores en el
    # proyecto, solo cuenta el piso. Las funciones de este bloque tapan las de
    # comun.ps1 solo dentro de él.
    Prueba 'Observar-Cierre: sin state.last_seq o sin ack_floor.stream_seq no hay cierre; con los dos, sí' {
        & {
            function Contenedores([string]$Proyecto) { @() }
            function Leer-Jsz { [pscustomobject]@{ name = 'TELEMETRIA'; state = [pscustomobject]@{ messages = 0 }; consumer_detail = @([pscustomobject]@{ name = 'persistencia'; ack_floor = [pscustomobject]@{ stream_seq = 5 } }) } }
            $c = Observar-Cierre 'inventado' 1
            Igual "$($c.cierre) | $($c.inconcluso -join '; ')" 'no alcanzado | sin observación de la última secuencia de TELEMETRIA (falta el stream o state.last_seq)' 'sin last_seq'
            function Leer-Jsz { [pscustomobject]@{ name = 'TELEMETRIA'; state = [pscustomobject]@{ last_seq = 5 }; consumer_detail = @([pscustomobject]@{ name = 'persistencia'; ack_floor = [pscustomobject]@{ consumer_seq = 5 } }) } }
            $c = Observar-Cierre 'inventado' 1
            Igual "$($c.cierre) | $($c.inconcluso -join '; ')" 'no alcanzado | sin observación del piso de confirmación (falta el consumidor persistencia o ack_floor.stream_seq)' 'sin ack_floor.stream_seq'
            function Leer-Jsz { [pscustomobject]@{ name = 'TELEMETRIA'; state = [pscustomobject]@{ last_seq = 5 }; consumer_detail = @([pscustomobject]@{ name = 'persistencia'; ack_floor = [pscustomobject]@{ stream_seq = 5 } }) } }
            $c = Observar-Cierre 'inventado' 1
            Igual "$($c.cierre) $($c.objetivo)" 'alcanzado 5' 'con los dos campos'
        }
    }
    # Plazos: un script colgado se corta por su PID.
    Prueba 'Script-Con-Plazo: un script que no termina se detiene al vencer el plazo' {
        $colgado = Join-Path $Carpeta 'colgado.ps1'
        Escribir $colgado "Start-Sleep -Seconds 600`n"
        $t = Get-Date
        $r = Script-Con-Plazo $colgado @() 3 (Join-Path $Carpeta 'salida-colgado.txt')
        $s = ((Get-Date) - $t).TotalSeconds
        Igual "$($r.vencido) $($r.codigo)" 'True ' 'vencido'
        if ($s -gt 20) { throw "tardó $s s en cortarlo" }
    }
}

# ---------------------------------------------------------------------------
if ($Parte -in 'todo', 'contenedores', 'escala') {
    $proyecto = 'prueba-a12-herramientas'
    $red = "${proyecto}_interna"
    $alpine = 'alpine:3.24.4@sha256:f59abe656b692d901e184be3445e084786602108599d2a51d229c0f5a48c71bf'
    $natsBox = 'natsio/nats-box:0.20.1@sha256:dd57687c32199867bfc42823e935174f37754a4281de957d6717469948b5b18b'

    function Limpiar {
        $ids = @(docker ps -aq --filter "label=prueba-a12=juguete" | Where-Object { $_ })
        $ids += @(docker ps -aq --filter "name=a11-captura-$proyecto" | Where-Object { $_ })
        $ids += @(docker ps -aq --filter "name=a12-metricas-$proyecto" | Where-Object { $_ })
        if ($ids.Count -gt 0) { Ejecutar-Nativo { docker rm -f $ids } | Out-Null }
        Ejecutar-Nativo { docker compose -p $proyecto down -v } | Out-Null
    }
    # Contenedor de juguete con las etiquetas de Compose que buscan los scripts
    # (Contenedor, en comun.ps1). Compose no lo administra.
    function Juguete([string]$Servicio, [string[]]$Opciones, [string]$Imagen, [string[]]$Comando) {
        $id = docker run -d --name "prueba-a12-$Servicio" --network $red --label 'prueba-a12=juguete' --label "com.docker.compose.project=$proyecto" --label "com.docker.compose.service=$Servicio" @Opciones $Imagen @Comando
        Exigir-Exito "docker run de $Servicio"
        $id
    }
    # Lanza un script en otro PowerShell y espera su archivo de lista.
    function Lanzar([string]$Script, [string]$Sub, [string[]]$Argumentos, [string]$ArchivoLista) {
        $base = [IO.Path]::GetFileNameWithoutExtension($Script)
        $p = Start-Process powershell.exe -ArgumentList (@('-NoProfile', '-File', (Join-Path $PSScriptRoot $Script)) + $Argumentos) `
            -RedirectStandardOutput (Join-Path $Sub "salida-$base.txt") -RedirectStandardError (Join-Path $Sub "errores-$base.txt") -PassThru -WindowStyle Hidden
        [void]$p.Handle
        $lista = Join-Path $Sub $ArchivoLista
        for ($k = 0; $k -lt 450; $k++) {
            if (Test-Path -LiteralPath $lista) { return $p }
            if ($p.HasExited) { throw "$Script terminó antes de quedar lista (código $($p.ExitCode)): $(Get-Content -Raw (Join-Path $Sub "errores-$base.txt"))" }
            Start-Sleep -Milliseconds 200
        }
        throw "$Script no quedó lista en 90 s"
    }
    function Escribir-Puntos([string[]]$Lineas) {
        for ($k = 0; $k -lt $Lineas.Count; $k += 10000) {
            $parte = $Lineas[$k..([Math]::Min($k + 9999, $Lineas.Count - 1))]
            $cuerpo = [Text.Encoding]::UTF8.GetBytes(($parte -join "`n") + "`n")
            $r = Invoke-WebRequest -UseBasicParsing -Method Post -Uri "$InfluxUrl/write?db=middleware" -Body $cuerpo -ContentType 'text/plain; charset=utf-8'
            if ($r.StatusCode -ne 204) { throw "La escritura de prueba en InfluxDB respondió $($r.StatusCode)" }
        }
    }
    function NatsBox([string[]]$Argumentos) {
        Ejecutar-Nativo { docker run --rm --network $red $natsBox nats -s nats://nats:4222 @Argumentos }
        Exigir-Exito "nats $($Argumentos -join ' ')"
    }
    function Esperar-Ping {
        for ($k = 0; $k -lt 60; $k++) {
            try { if ((Invoke-WebRequest -UseBasicParsing "$InfluxUrl/ping" -TimeoutSec 2).StatusCode -eq 204) { return } } catch { }
            Start-Sleep -Seconds 1
        }
        throw 'InfluxDB de prueba no respondió /ping en 60 s'
    }

    $ocupados = @(docker ps --filter publish=8086 -q) + @(docker ps --filter publish=8222 -q) | Where-Object { $_ }
    if ($ocupados.Count -gt 0) { throw 'Los puertos 8086 u 8222 están en uso: bajar el entorno principal y los ensayos antes de esta parte' }
    Limpiar
    $salidaUp = Ejecutar-Nativo { docker compose -p $proyecto up -d --wait nats influxdb }
    if ($LASTEXITCODE -ne 0) { throw "docker compose up de NATS e InfluxDB de prueba falló: $($salidaUp -join ' | ')" }
    Esperar-Ping
    $absoluta = $Carpeta
}

# ---------------------------------------------------------------------------
if ($Parte -eq 'todo' -or $Parte -eq 'contenedores') {
    try {
        Prueba 'Consultar-Influx-Guardando guarda la respuesta comprimida y no la sobrescribe' {
            $t = (Ns-Ahora) - 20000000000000
            Escribir-Puntos @("telemetria,activo=equipo-1,fuente=modbus-01,unidad=°C,variable=temperatura valor=23.5 $t")
            $ruta = Join-Path $Carpeta 'respuesta-prueba.json.gz'
            $r = Consultar-Influx-Guardando "SELECT valor FROM telemetria WHERE time = $t GROUP BY unidad" $ruta
            Igual "$($r.series.Count) $($r.series[0].tags.unidad) $($r.series[0].values[0][1])" '1 °C 23.5' 'serie'
            $gz = New-Object IO.Compression.GZipStream([IO.File]::OpenRead($ruta), [IO.Compression.CompressionMode]::Decompress)
            $ms = New-Object IO.MemoryStream
            $gz.CopyTo($ms); $gz.Dispose()
            $bytes = $ms.ToArray()
            Igual $bytes.Length $r.bytes 'bytes sin comprimir'
            $texto = [Text.Encoding]::UTF8.GetString($bytes)
            Contiene $texto '"°C"' 'respuesta cruda en UTF-8'
            Falla-Con { Consultar-Influx-Guardando "SELECT valor FROM telemetria WHERE time = $t" $ruta } 'ya existe y no se sobrescribe'
        }

        # Persistencia de juguete: imita las dos líneas del log de la real que
        # leen hitos-corte y analizar-corte (lote.go). Cuando InfluxDB vuelve
        # a responder después de un fallo, confirma los mensajes de
        # TELEMETRIA, así el piso de confirmación alcanza la secuencia
        # objetivo. Al arrancar no consume: si lo hiciera, podría quedarse
        # esperando mensajes mientras la prueba corta y restablece la base, y
        # no vería el fallo (pasó el 30/11/2026).
        Escribir (Join-Path $Carpeta 'persistencia-juguete.sh') @'
estado=inicio
while true; do
  if wget -q -T 1 -O /dev/null http://influxdb:8086/ping; then
    if [ "$estado" != ok ]; then
      echo "persistencia de juguete (datos inventados para la prueba): telemetria: InfluxDB respondió 204 (primera escritura desde el arranque o desde el último fallo): se confirman 1 mensajes"
      if [ "$estado" = fallo ]; then nats -s nats://nats:4222 consumer next TELEMETRIA persistencia --count 3 --ack --wait 5s > /dev/null 2>&1; fi
      estado=ok
    fi
  elif [ "$estado" != fallo ]; then
    echo "persistencia de juguete (datos inventados para la prueba): telemetria: escritura fallida, 3 mensajes quedan para reentrega (se registra solo el primer fallo hasta el próximo 204): error inventado"
    estado=fallo
  fi
  sleep 0.2
done
'@
        NatsBox @('stream', 'add', 'TELEMETRIA', '--subjects', 'telemetria.>', '--storage', 'file', '--retention', 'work', '--defaults') | Out-Null
        NatsBox @('consumer', 'add', 'TELEMETRIA', 'persistencia', '--pull', '--ack', 'explicit', '--defaults') | Out-Null
        [void](Juguete 'persistencia' @('-v', "${absoluta}:/t") $natsBox @('sh', '/t/persistencia-juguete.sh'))
        # Antes de cortar, el juguete tiene que haber visto la base: su primera
        # línea es el 204 del arranque.
        $visto = $false
        for ($k = 0; $k -lt 100 -and -not $visto; $k++) {
            $visto = ((Ejecutar-Nativo { docker logs prueba-a12-persistencia }) -join "`n").Contains('InfluxDB respondió 204')
            if (-not $visto) { Start-Sleep -Milliseconds 200 }
        }
        if (-not $visto) { throw 'La persistencia de juguete no vio la base en 20 s' }
        function Publicar-Telemetria { foreach ($k in 1..3) { NatsBox @('pub', 'telemetria.prueba', "evento $k") | Out-Null } }

        # Corte por detención y su restablecimiento.
        $sub = Subcarpeta 'corte-detener'
        $codigo = Correr $sub 'cortar-base' 'cortar-base.ps1' @('-Carpeta', $sub, '-Proyecto', $proyecto, '-Modo', 'detener')
        $estadoInflux = (Contenedor $proyecto 'influxdb').State.Status
        Prueba 'cortar-base -Modo detener: orden, retorno y estado observado; InfluxDB queda detenida' {
            Igual $codigo 0 'código'
            Igual $estadoInflux 'exited' 'estado del contenedor'
            $p = @(Import-Csv -LiteralPath (Join-Path $sub 'corte.csv') -Encoding UTF8)
            Igual (($p | ForEach-Object { $_.paso }) -join ', ') 'Estado antes del corte, Orden del corte, Retorno del comando, Estado observado' 'pasos'
            Igual $p[1].detalle 'docker compose stop influxdb' 'orden'
            Empieza $p[3].detalle 'Status=exited, Running=False, Paused=False' 'estado observado'
            Igual (Linea (Join-Path $sub 'corte.txt') 'resultado:') 'resultado: corte en curso' 'resultado'
        }
        $sub2 = Subcarpeta 'corte-ya-detenida'
        $codigo = Correr $sub2 'cortar-base' 'cortar-base.ps1' @('-Carpeta', $sub2, '-Proyecto', $proyecto, '-Modo', 'detener')
        Prueba 'cortar-base no corta una base que ya está detenida' {
            if ($codigo -eq 0) { throw 'terminó bien y no debía' }
            Contiene (Salida $sub2 'cortar-base') 'tiene que estar corriendo y sin pausa' 'motivo'
        }
        Publicar-Telemetria
        $codigo = Correr $sub 'hitos-corte' 'hitos-corte.ps1' @('-Carpeta', $sub, '-Proyecto', $proyecto, '-Modo', 'detener', '-PlazoSegundos', '60')
        Prueba 'hitos-corte -Modo detener: orden de restablecimiento, arranque del contenedor, /ping, 204 de telemetría y alcance, con ms desde la orden' {
            Igual $codigo 0 'código'
            $h = @(Import-Csv -LiteralPath (Join-Path $sub 'hitos.csv') -Encoding UTF8)
            $nombres = @($h | ForEach-Object { $_.hito })
            foreach ($n in 'Se leyó la secuencia objetivo', 'Orden de restablecimiento', 'Volvió docker compose start', 'Arrancó el contenedor de InfluxDB', 'La base volvió a responder', 'Telemetría volvió a escribirse', 'El consumidor alcanzó la secuencia objetivo') {
                if ($nombres -notcontains $n) { throw "falta el hito '$n' (hay: $($nombres -join '; '))" }
            }
            Igual ($h | Where-Object { $_.hito -eq 'Orden de restablecimiento' }).desde_orden_ms '0' 'la orden es el cero'
            foreach ($x in $h | Where-Object { $_.hito -ne 'Se leyó la secuencia objetivo' -and $_.hito -ne 'Arrancó el contenedor de InfluxDB' }) {
                if ([int64]$x.desde_orden_ms -lt 0) { throw "el hito '$($x.hito)' quedó antes de la orden ($($x.desde_orden_ms) ms)" }
            }
            Contiene (($h | Where-Object { $_.hito -eq 'El consumidor alcanzó la secuencia objetivo' }).detalle) 'ms desde la orden' 'lectura anterior del cruce'
            Igual (Linea (Join-Path $sub 'hitos.txt') 'modo:') 'modo: detener (docker compose start influxdb)' 'modo'
        }
        Esperar-Ping

        # Pausa y su restablecimiento.
        $sub = Subcarpeta 'corte-pausar'
        $codigo = Correr $sub 'cortar-base' 'cortar-base.ps1' @('-Carpeta', $sub, '-Proyecto', $proyecto, '-Modo', 'pausar')
        $estadoInflux = (Contenedor $proyecto 'influxdb').State.Status
        Prueba 'cortar-base -Modo pausar: InfluxDB queda en pausa' {
            Igual $codigo 0 'código'
            Igual $estadoInflux 'paused' 'estado del contenedor'
            Igual (@(Import-Csv -LiteralPath (Join-Path $sub 'corte.csv') -Encoding UTF8)[1]).detalle 'docker compose pause influxdb' 'orden'
        }
        $sub2 = Subcarpeta 'hitos-modo-cambiado'
        $codigo = Correr $sub2 'hitos-corte' 'hitos-corte.ps1' @('-Carpeta', $sub2, '-Proyecto', $proyecto, '-Modo', 'detener', '-PlazoSegundos', '5')
        Prueba 'hitos-corte -Modo detener con la base en pausa: no restablece' {
            if ($codigo -eq 0) { throw 'terminó bien y no debía' }
            Contiene (Salida $sub2 'hitos-corte') 'ya está corriendo' 'motivo'
        }
        Start-Sleep -Seconds 2
        Publicar-Telemetria
        $codigo = Correr $sub 'hitos-corte' 'hitos-corte.ps1' @('-Carpeta', $sub, '-Proyecto', $proyecto, '-Modo', 'pausar', '-PlazoSegundos', '60')
        Prueba 'hitos-corte -Modo pausar: unpause con el mismo arranque, sin hito de arranque, /ping y alcance' {
            Igual $codigo 0 'código'
            $h = @(Import-Csv -LiteralPath (Join-Path $sub 'hitos.csv') -Encoding UTF8)
            $nombres = @($h | ForEach-Object { $_.hito })
            if ($nombres -contains 'Arrancó el contenedor de InfluxDB') { throw 'con unpause no hay arranque nuevo' }
            Contiene (($h | Where-Object { $_.hito -eq 'Volvió docker compose unpause' }).detalle) 'el proceso siguió con el mismo arranque' 'arranque'
            foreach ($n in 'La base volvió a responder', 'Telemetría volvió a escribirse', 'El consumidor alcanzó la secuencia objetivo') {
                if ($nombres -notcontains $n) { throw "falta el hito '$n'" }
            }
        }
        $sub2 = Subcarpeta 'hitos-sin-pausa'
        $codigo = Correr $sub2 'hitos-corte' 'hitos-corte.ps1' @('-Carpeta', $sub2, '-Proyecto', $proyecto, '-Modo', 'pausar', '-PlazoSegundos', '5')
        Prueba 'hitos-corte -Modo pausar con la base sin pausa: no restablece' {
            if ($codigo -eq 0) { throw 'terminó bien y no debía' }
            Contiene (Salida $sub2 'hitos-corte') 'no está en pausa' 'motivo'
        }

        # Corte sin atraso: nada se publica durante el corte, así que el piso
        # ya está en la secuencia objetivo antes de la orden de restablecimiento.
        Esperar-Ping
        $sub = Subcarpeta 'corte-sin-atraso'
        [void](Correr $sub 'cortar-base' 'cortar-base.ps1' @('-Carpeta', $sub, '-Proyecto', $proyecto, '-Modo', 'detener'))
        $codigo = Correr $sub 'hitos-corte' 'hitos-corte.ps1' @('-Carpeta', $sub, '-Proyecto', $proyecto, '-Modo', 'detener', '-PlazoSegundos', '30')
        Prueba 'hitos-corte con el piso ya en el objetivo antes de la orden: no hay cruce que atribuir y no se emite el hito de alcance' {
            Igual $codigo 0 'código'
            $h = @(Import-Csv -LiteralPath (Join-Path $sub 'hitos.csv') -Encoding UTF8 | ForEach-Object { $_.hito })
            if ($h -contains 'El consumidor alcanzó la secuencia objetivo') { throw 'emitió el hito de alcance' }
            Empieza (Linea (Join-Path $sub 'hitos.txt') 'El piso de confirmación ya estaba') 'El piso de confirmación ya estaba en la secuencia objetivo antes de la orden' 'línea'
            $s = @(Import-Csv -LiteralPath (Join-Path $sub 'sondeo.csv') -Encoding UTF8)
            if ($s.Count -lt 1 -or -not $s[0].inicio -or -not $s[0].fin) { throw 'el sondeo no tiene inicio y fin por lectura' }
        }
        Esperar-Ping

        # Una base en pausa no cuelga una consulta, y un script que se cuelga
        # con la base cortada no la deja cortada.
        $sub = Subcarpeta 'emergencia'
        [void](Correr $sub 'cortar-base' 'cortar-base.ps1' @('-Carpeta', $sub, '-Proyecto', $proyecto, '-Modo', 'pausar'))
        $previo = $PlazoInfluxSegundos
        $PlazoInfluxSegundos = 2
        $t = Get-Date
        $fallo = $null
        try { [void](Consultar-Influx 'SHOW DATABASES') } catch { $fallo = $_.Exception.Message }
        $segundosConsulta = ((Get-Date) - $t).TotalSeconds
        $PlazoInfluxSegundos = $previo
        $colgado = Join-Path $sub 'colgado.ps1'
        Escribir $colgado "Start-Sleep -Seconds 600`n"
        $r = Script-Con-Plazo $colgado @() 3 (Join-Path $sub 'salida-colgado.txt')
        $emergencia = Restablecer-Si-Cortada $proyecto 'pausar' 60
        $estadoDespues = (Contenedor $proyecto 'influxdb').State
        $otra = Restablecer-Si-Cortada $proyecto 'pausar' 60
        Escribir (Join-Path $sub 'emergencia.txt') "consulta con la base en pausa: $segundosConsulta s, $fallo`nscript colgado: vencido $($r.vencido)`nrestablecimiento: $emergencia`nsegundo intento: $otra`n"
        Prueba 'con la base en pausa, una consulta vence su plazo; un script colgado se corta y Restablecer-Si-Cortada reanuda la base, una sola vez' {
            if ($null -eq $fallo) { throw 'la consulta respondió con la base en pausa' }
            if ($segundosConsulta -gt 15) { throw "la consulta tardó $segundosConsulta s en fallar" }
            Igual $r.vencido 'True' 'script colgado'
            Empieza $emergencia 'docker compose unpause influxdb: código 0, estado observado después running' 'restablecimiento'
            Igual "$($estadoDespues.Running) $($estadoDespues.Paused)" 'True False' 'estado'
            Igual "$otra" '' 'no restablece una base que no está cortada'
        }
        Esperar-Ping

        # Captura del bus de métricas: un publicador de juguete manda muestras
        # con la forma de internal/metricas, y en el segundo caso una línea
        # que no es una muestra.
        foreach ($caso in @(@('metricas-bus', ''), @('metricas-bus-con-basura', 'esto no es una muestra'))) {
            $sub = Subcarpeta $caso[0]
            # El publicador arranca antes que la captura, porque la captura
            # queda lista recién al recibir la primera muestra.
            Escribir (Join-Path $sub 'publicador.sh') (@'
i=0
while [ $i -lt 30 ]; do
  ts=$((1795000000000000000 + i))
  nats -s nats://nats:4222 pub metricas.prueba "{\"medicion\":\"contadores\",\"etiquetas\":{\"componente\":\"prueba\"},\"enteros\":{\"arranque\":1,\"leidas\":$i},\"timestamp\":$ts}" > /dev/null 2>&1
  i=$((i+1))
  sleep 0.3
done
'@ + "`n" + $(if ($caso[1]) { "nats -s nats://nats:4222 pub metricas.prueba '$($caso[1])' > /dev/null 2>&1`n" } else { '' }))
            $publicador = (Juguete "publicador-$($caso[0])" @('-v', "${sub}:/t") $natsBox @('sh', '/t/publicador.sh'))
            try {
                $proceso = Lanzar 'capturar-metricas.ps1' $sub @('-Carpeta', $sub, '-Proyecto', $proyecto, '-DuracionSegundos', '25') 'metricas-bus-lista.txt'
                [void](docker wait $publicador)
                $proceso.WaitForExit()
                $codigo = $proceso.ExitCode
            } catch { $codigo = "no se pudo lanzar: $($_.Exception.Message)" }
            $info = Join-Path $sub 'metricas-bus-info.txt'
            if ($caso[1]) {
                Prueba 'capturar-metricas con una línea que no es una muestra: la captura queda incompleta' {
                    Igual $codigo 0 'código'
                    Contiene (Linea $info 'completa:') '1 líneas que no son una muestra' 'completa'
                }
            } else {
                Prueba 'capturar-metricas: lista con la primera muestra, todas las muestras byte por byte y la captura completa' {
                    Igual $codigo 0 'código'
                    Igual (Linea $info 'completa:') 'completa: si' 'completa'
                    $l = @([IO.File]::ReadAllLines((Join-Path $sub 'metricas-bus.txt'), [Text.Encoding]::UTF8))
                    # El publicador arranca antes que la suscripción, así que las
                    # primeras muestras pueden no estar (cuántas depende de lo que
                    # tarde en lanzarse PowerShell: el 30/11/2026 llegaron de la 13
                    # a la 29). Lo que se exige: desde la primera capturada, todas
                    # seguidas hasta la última, sin huecos.
                    $n = @($l | ForEach-Object { [int]([regex]::Match($_, '"leidas":(\d+)').Groups[1].Value) })
                    if ($n.Count -lt 5) { throw "se capturaron $($n.Count) muestras" }
                    for ($k = 1; $k -lt $n.Count; $k++) { if ($n[$k] -ne $n[$k - 1] + 1) { throw "hueco entre las muestras $($n[$k - 1]) y $($n[$k])" } }
                    Igual $l[-1] '{"medicion":"contadores","etiquetas":{"componente":"prueba"},"enteros":{"arranque":1,"leidas":29},"timestamp":1795000000000000029}' 'última muestra'
                    Igual (Linea $info 'codigo de salida de nats sub:') 'codigo de salida de nats sub: 130' 'código de nats sub'
                }
            }
        }

        # Captura Modbus desde la red del adaptador: el adaptador de juguete
        # consulta al simulador de juguete, y la captura se engancha al
        # adaptador.
        Escribir (Join-Path $Carpeta 'servidor-modbus.sh') @'
{ sleep 0.5; printf '\000\001\000\000\000\013\001\003\010\000\353\004\260\000\001\000\002'; sleep 1; } | nc -l -p 5020 > /dev/null
sleep 3600
'@
        Escribir (Join-Path $Carpeta 'cliente-modbus.sh') @'
{ printf '\000\001\000\000\000\006\001\003\000\000\000\004'; sleep 2; } | nc -w 3 prueba-a12-simulador-modbus 5020 > /dev/null
'@
        [void](Juguete 'simulador-modbus' @('-v', "${absoluta}:/t") $alpine @('sh', '/t/servidor-modbus.sh'))
        [void](Juguete 'adaptador-modbus' @('-v', "${absoluta}:/t") $alpine @('sleep', '3600'))
        $sub = Subcarpeta 'captura-adaptador-modbus'
        try {
            $proceso = Lanzar 'capturar-red.ps1' $sub @('-Carpeta', $sub, '-Proyecto', $proyecto, '-Servicio', 'adaptador-modbus', '-DuracionSegundos', '8') 'captura-adaptador-modbus-lista.txt'
            Ejecutar-Nativo { docker exec prueba-a12-adaptador-modbus sh /t/cliente-modbus.sh } | Out-Null
            $proceso.WaitForExit()
            $codigo = $proceso.ExitCode
        } catch { $codigo = "no se pudo lanzar: $($_.Exception.Message)" }
        Prueba 'capturar-red -Servicio adaptador-modbus: los registros de la respuesta, vistos desde la red del adaptador' {
            Igual $codigo 0 'código'
            Igual (Linea (Join-Path $sub 'captura-adaptador-modbus.txt') 'completa:') 'completa: si' 'completa'
            $r = @(Import-Csv -LiteralPath (Join-Path $sub 'registros-modbus.csv') -Encoding UTF8 | ForEach-Object { "$($_.transaccion):$($_.direccion)=$($_.valor)" })
            Igual ($r -join ' ') '1:0=235 1:1=1200 1:2=1 1:3=2' 'registros'
            Empieza (Linea (Join-Path $sub 'captura-adaptador-modbus.txt') 'decodificacion:') 'decodificacion: hecha' 'decodificación'
            Igual (Linea (Join-Path $sub 'captura-adaptador-modbus.txt') 'tshark:') 'tshark: límite de memoria 1g sin swap, código de salida de tshark 0, OOMKilled=false' 'tshark'
            Contiene (Linea (Join-Path $sub 'captura-adaptador-modbus.txt') 'memoria libre antes de decodificar:') 'máquina de Docker (MemAvailable) ' 'memoria libre'
        }

        # La misma captura con un límite de memoria chico para tshark (16m):
        # Docker lo detiene por falta de memoria, la decodificación queda
        # pendiente con el pcap guardado y capturar-red termina bien. Después
        # decodificar-captura la completa con el límite normal. Con 6m, el
        # mínimo que acepta Docker, una vez runc no pudo ni crear el
        # contenedor (código 125 de docker run): 16m deja arrancar a tshark y
        # que el kernel lo mate al leer el pcap. El simulador de juguete vuelve
        # a escuchar una vez.
        Escribir (Join-Path $Carpeta 'servidor-modbus-otra-vez.sh') @'
{ sleep 0.5; printf '\000\001\000\000\000\013\001\003\010\000\353\004\260\000\001\000\002'; sleep 1; } | nc -l -p 5020 > /dev/null
'@
        Ejecutar-Nativo { docker exec -d prueba-a12-simulador-modbus sh /t/servidor-modbus-otra-vez.sh } | Out-Null
        $sub = Subcarpeta 'captura-tshark-sin-memoria'
        try {
            $proceso = Lanzar 'capturar-red.ps1' $sub @('-Carpeta', $sub, '-Proyecto', $proyecto, '-Servicio', 'adaptador-modbus', '-DuracionSegundos', '8', '-LimiteTshark', '16m') 'captura-adaptador-modbus-lista.txt'
            Ejecutar-Nativo { docker exec prueba-a12-adaptador-modbus sh /t/cliente-modbus.sh } | Out-Null
            $proceso.WaitForExit()
            $codigo = $proceso.ExitCode
        } catch { $codigo = "no se pudo lanzar: $($_.Exception.Message)" }
        $info = Join-Path $sub 'captura-adaptador-modbus.txt'
        Prueba 'capturar-red con tshark limitado a 16m: Docker lo detiene por falta de memoria (OOMKilled=true, 137), la decodificación queda pendiente y el pcap guardado' {
            Igual $codigo 0 'código'
            Contiene (Linea $info 'decodificacion:') 'tshark terminó por falta de memoria: Docker informó OOMKilled=true, con el límite de 16m sin swap; código de salida de tshark 137' 'decodificación'
            Empieza (Linea $info 'completa:') 'completa: no (decodificación pendiente: tshark terminó por falta de memoria' 'completa'
            Igual (Linea $info 'problemas de la captura:') 'problemas de la captura: ninguno' 'problemas de la captura'
            if (-not (Test-Path -LiteralPath (Join-Path $sub 'captura-adaptador-modbus.pcap.gz'))) { throw 'no quedó el pcap' }
            if (Test-Path -LiteralPath (Join-Path $sub 'registros-modbus.csv')) { throw 'escribió registros-modbus.csv sin decodificar' }
            Empieza (Estado-Captura $sub 'captura-adaptador-modbus.txt') 'no (decodificación pendiente' 'estado efectivo antes de decodificar'
            if (@(docker ps -aq --filter 'name=a12-tshark-' | Where-Object { $_ }).Count -gt 0) { throw 'quedó un contenedor de tshark sin borrar' }
        }
        $c1 = Correr $sub 'decodificar' 'decodificar-captura.ps1' @('-Carpeta', $sub, '-Servicio', 'adaptador-modbus')
        $c2 = Correr $sub 'decodificar-otra-vez' 'decodificar-captura.ps1' @('-Carpeta', $sub, '-Servicio', 'adaptador-modbus')
        Prueba 'decodificar-captura completa la decodificación pendiente con el límite normal y no sobrescribe' {
            Igual $c1 0 'código'
            $r = @(Import-Csv -LiteralPath (Join-Path $sub 'registros-modbus.csv') -Encoding UTF8 | ForEach-Object { "$($_.transaccion):$($_.direccion)=$($_.valor)" })
            Igual ($r -join ' ') '1:0=235 1:1=1200 1:2=1 1:3=2' 'registros'
            $posterior = Join-Path $sub 'decodificacion-adaptador-modbus.txt'
            Igual (Linea $posterior 'completa:') 'completa: si' 'completa'
            Igual (Linea $posterior 'tshark:') 'tshark: límite de memoria 1g sin swap, código de salida de tshark 0, OOMKilled=false' 'tshark'
            Contiene (Linea $posterior 'memoria libre antes de decodificar:') 'máquina de Docker (MemAvailable) ' 'memoria libre'
            Igual (Estado-Captura $sub 'captura-adaptador-modbus.txt') 'si' 'estado efectivo después de decodificar'
            Empieza (Linea $info 'completa:') 'completa: no (decodificación pendiente' 'el archivo de la captura no cambia'
            if ($c2 -eq 0) { throw 'decodificó dos veces sobre los mismos archivos' }
        }

        # docker run que no arranca el contenedor de tshark, de forma
        # determinista: Docker rechaza un límite de 1m (el mínimo es 6 MB) con
        # el código 125 de docker run, sin crear el contenedor. tshark no llega
        # a ejecutarse, y el diagnóstico lo dice así, distinto de un OOM.
        Ejecutar-Nativo { docker exec -d prueba-a12-simulador-modbus sh /t/servidor-modbus-otra-vez.sh } | Out-Null
        $sub = Subcarpeta 'captura-docker-run-125'
        try {
            $proceso = Lanzar 'capturar-red.ps1' $sub @('-Carpeta', $sub, '-Proyecto', $proyecto, '-Servicio', 'adaptador-modbus', '-DuracionSegundos', '8', '-LimiteTshark', '1m') 'captura-adaptador-modbus-lista.txt'
            Ejecutar-Nativo { docker exec prueba-a12-adaptador-modbus sh /t/cliente-modbus.sh } | Out-Null
            $proceso.WaitForExit()
            $codigo = $proceso.ExitCode
        } catch { $codigo = "no se pudo lanzar: $($_.Exception.Message)" }
        $info = Join-Path $sub 'captura-adaptador-modbus.txt'
        $c1 = Correr $sub 'decodificar' 'decodificar-captura.ps1' @('-Carpeta', $sub, '-Servicio', 'adaptador-modbus')
        Prueba 'capturar-red con docker run fallido (código 125, límite 1m): diagnóstico distinto del OOM, decodificación pendiente, pcap guardado y decodificable después' {
            Igual $codigo 0 'código'
            $d = Linea $info 'decodificacion:'
            Contiene $d 'docker run no pudo arrancar el contenedor de tshark (código 125 de docker run' 'diagnóstico'
            Contiene $d 'tshark no llegó a ejecutarse' 'tshark no corrió'
            Contiene $d 'Minimum memory limit allowed is 6MB' 'mensaje de Docker'
            if ($d.Contains('OOMKilled=true') -or $d.Contains('falta de memoria')) { throw "se informó como OOM: $d" }
            if (-not (Test-Path -LiteralPath (Join-Path $sub 'captura-adaptador-modbus.pcap.gz'))) { throw 'no quedó el pcap' }
            Igual $c1 0 'código de decodificar-captura'
            Igual (Linea (Join-Path $sub 'decodificacion-adaptador-modbus.txt') 'completa:') 'completa: si' 'decodificación posterior'
            $r = @(Import-Csv -LiteralPath (Join-Path $sub 'registros-modbus.csv') -Encoding UTF8 | ForEach-Object { "$($_.transaccion):$($_.direccion)=$($_.valor)" })
            Igual ($r -join ' ') '1:0=235 1:1=1200 1:2=1 1:3=2' 'registros'
        }

        # porcentaje-persistido con la captura del núcleo pendiente de
        # decodificar y una captura del broker: no calcula solo con MQTT.
        $sub = Subcarpeta 'porcentaje-decodificacion-pendiente'
        Escribir (Join-Path $sub 'captura-nucleo.txt') "datos inventados para la prueba`nservicio: nucleo`ndecodificacion: pendiente (inventada)`ncompleta: no (decodificación pendiente: inventada)`n"
        Escribir (Join-Path $sub 'mqtt-broker.txt') "1795000000.000000000 planta/linea1/compresor-1 {`"ts`":`"2026-11-30T05:00:00.000-03:00`",`"presion_bar`":1.0}`n"
        Escribir (Join-Path $sub 'mqtt-broker-info.txt') "datos inventados para la prueba`ninicio: 2026-11-30T04:59:00.000-03:00`ncompleta: si`n"
        $c = Correr $sub 'porcentaje' 'porcentaje-persistido.ps1' @('-Carpeta', $sub, '-Proyecto', $proyecto, '-EsperaMaximaSegundos', '5')
        Prueba 'porcentaje-persistido no calcula solo con MQTT si la decodificación de la captura del núcleo está pendiente' {
            if ($c -eq 0) { throw 'terminó bien' }
            Contiene (Salida $sub 'porcentaje') 'la decodificación está pendiente' 'salida'
            if (Test-Path -LiteralPath (Join-Path $sub 'porcentaje.txt')) { throw 'escribió porcentaje.txt' }
        }

        # Capturas obligatorias del porcentaje: MQTT nunca sale de la entrada
        # del núcleo, y sin la captura de una fuente esperada no hay porcentaje.
        $lecturaMqtt = [pscustomobject]@{ captura_ns = '1'; hora_captura = ''; trama = '1'; conexion = '0'; fuente = 'mqtt-01'; origen = 'planta/linea1/compresor-1:presion_bar'; valor = '1.25'; timestamp = '1795000000000000000' }
        $lecturaModbus = [pscustomobject]@{ captura_ns = '1'; hora_captura = ''; trama = '1'; conexion = '0'; fuente = 'modbus-01'; origen = 'holding:0'; valor = '235'; timestamp = '1795000000000000000' }
        $casos = @(
            @('porcentaje-mqtt-sin-broker', @($lecturaModbus, $lecturaMqtt), $false, @(), 'MQTT no se toma de la entrada del núcleo'),
            @('porcentaje-sin-captura-broker', @($lecturaModbus), $false, @('-FuentesEsperadas', 'modbus-01,mqtt-01'), 'Falta la captura del broker'),
            @('porcentaje-sin-mqtt-broker', @($lecturaModbus), $true, @(), 'Hay mqtt-broker-info.txt pero no mqtt-broker.txt')
        )
        foreach ($caso in $casos) {
            $sub = Subcarpeta $caso[0]
            Escribir (Join-Path $sub 'captura-nucleo.txt') "datos inventados para la prueba`nservicio: nucleo`ninicio: 2026-11-30T05:00:00.000-03:00`ncompleta: si`n"
            Csv (Join-Path $sub 'lecturas-nucleo.csv') $caso[1]
            if ($caso[2]) { Escribir (Join-Path $sub 'mqtt-broker-info.txt') "datos inventados para la prueba`ninicio: 2026-11-30T05:00:00.000-03:00`ncompleta: si`n" }
            $c = Correr $sub 'porcentaje' 'porcentaje-persistido.ps1' (@('-Carpeta', $sub, '-Proyecto', $proyecto, '-EsperaMaximaSegundos', '5') + $caso[3])
            Prueba "porcentaje-persistido no calcula: $($caso[0])" {
                if ($c -eq 0) { throw 'terminó bien' }
                Contiene (Salida $sub 'porcentaje') $caso[4] 'motivo'
                if (Test-Path -LiteralPath (Join-Path $sub 'porcentaje.txt')) { throw 'escribió porcentaje.txt' }
            }
        }

        # registrar-tablero.
        $sub = Subcarpeta 'tablero'
        Escribir (Join-Path $sub 'tablero-durante.png') 'imagen inventada para la prueba'
        $c1 = Correr $sub 'apertura' 'registrar-tablero.ps1' @('-Carpeta', $sub, '-Captura', 'durante', '-Evento', 'apertura')
        $c2 = Correr $sub 'apertura-repetida' 'registrar-tablero.ps1' @('-Carpeta', $sub, '-Captura', 'durante', '-Evento', 'apertura')
        $c3 = Correr $sub 'cierre-sin-apertura' 'registrar-tablero.ps1' @('-Carpeta', $sub, '-Captura', 'despues', '-Evento', 'cierre')
        $c4 = Correr $sub 'cierre' 'registrar-tablero.ps1' @('-Carpeta', $sub, '-Captura', 'durante', '-Evento', 'cierre', '-Imagen', 'tablero-durante.png')
        Prueba 'registrar-tablero: apertura y cierre con su hora; rechaza una apertura repetida y un cierre sin apertura' {
            Igual "$c1 $c4" '0 0' 'códigos de apertura y cierre'
            if ($c2 -eq 0 -or $c3 -eq 0) { throw 'aceptó una apertura repetida o un cierre sin apertura' }
            $f = @(Import-Csv -LiteralPath (Join-Path $sub 'tablero.csv') -Encoding UTF8 | ForEach-Object { "$($_.captura)/$($_.evento)/$($_.imagen)" })
            Igual ($f -join ' ') 'durante/apertura/ durante/cierre/tablero-durante.png' 'filas'
        }

        # analizar-corte con datos inventados. W0 es el inicio de la ventana;
        # el corte va de W0 + 100 s a W0 + 200 s.
        $W0 = (Ns-Ahora) - 3000000000000
        function S([int]$Segundos) { $W0 + [int64]$Segundos * 1000000000 }
        Escribir-Puntos @(
            "telemetria,activo=equipo-1,fuente=modbus-01,unidad=°C,variable=temperatura valor=23.5 $(S 50)"
            "telemetria,activo=equipo-1,fuente=modbus-01,unidad=K,variable=temperatura valor=296.65 $(S 50)"
            "telemetria,activo=equipo-1,fuente=modbus-01,unidad=°C,variable=temperatura valor=23.6 $(S 150)"
            "telemetria,activo=compresor-1,fuente=mqtt-01,unidad=kPa,variable=presion valor=125 $(S 250)"
            "telemetria,activo=equipo-9,fuente=modbus-01,unidad=°C,variable=temperatura valor=40 $(S 150)"
            "telemetria,activo=equipo-1,fuente=modbus-01,unidad=°C,variable=temperatura valor=24 $(S 300)"
            "telemetria,activo=equipo-1,fuente=modbus-01,unidad=°C,variable=temperatura valor=22 $(S -10)"
            "telemetria,activo=equipo-8,fuente=modbus-01,unidad=°C,variable=temperatura valor=41 $(S 450)"
            "contadores,componente=adaptador-mqtt-01 pendientes=5i,arranque=7i $(S 185)"
            "contadores,componente=adaptador-mqtt-01 pendientes=3i,arranque=7i $(S 195)"
            "contadores,componente=adaptador-mqtt-01 pendientes=0i,arranque=7i $(S 210)"
            "contadores,componente=adaptador-modbus-01 pendientes=30i,arranque=8i $(S 105)"
            "contadores,componente=adaptador-modbus-01 pendientes=0i,arranque=8i $(S 110)"
        )
        # El cierre guardado a W0 + 400 s fija el fin de la ventana: el punto de
        # equipo-8 a W0 + 450 s queda afuera y no es un sobrante.
        function Preparar-Analisis([string]$Nombre, [string]$EstadoE3, [string]$DetalleCorte = 'datos inventados') {
            $s = Subcarpeta $Nombre
            Csv (Join-Path $s 'linea-de-tiempo.csv') @([pscustomobject]@{ hora = Hora-De-Ns $W0; ns = [string]$W0; evento = 'Inicio de la ventana'; detalle = 'datos inventados para la prueba' })
            Csv (Join-Path $s 'corte.csv') @([pscustomobject]@{ instante = Hora-De-Ns (S 100); instante_ns = [string](S 100); paso = 'Orden del corte'; detalle = $DetalleCorte })
            Csv (Join-Path $s 'hitos.csv') @(
                [pscustomobject]@{ instante = Hora-De-Ns (S 200); desde_orden_ms = '0'; hito = 'Orden de restablecimiento'; evidencia = ''; detalle = 'datos inventados' }
                [pscustomobject]@{ instante = Hora-De-Ns (S 201); desde_orden_ms = '1000'; hito = 'Telemetría volvió a escribirse'; evidencia = ''; detalle = 'datos inventados' }
            )
            Escribir (Join-Path $s 'cierre-guardado.txt') "datos inventados para la prueba`nobservado: $(Hora-De-Ns (S 400))`ncierre: alcanzado`nobjetivo: 5`n"
            Escribir (Join-Path $s 'porcentaje.txt') "estado: observado`n(datos inventados para la prueba)`n"
            $e = @(
                @('modbus-01', 'equipo-1', 'temperatura', '°C', (S 50), '23.5', 'correcta'),
                @('modbus-01', 'equipo-1', 'temperatura', '°C', (S 150), '23.6', 'correcta'),
                @('modbus-01', 'equipo-2', 'temperatura', '°C', (S 150), '30', $EstadoE3),
                @('mqtt-01', 'compresor-1', 'presion', 'kPa', (S 250), '125', 'correcta'),
                @('mqtt-01', 'compresor-2', 'presion', 'kPa', (S 250), '125', 'falta')
            )
            Csv (Join-Path $s 'esperadas.csv') @($e | ForEach-Object { [pscustomobject]@{ fuente = $_[0]; activo = $_[1]; variable = $_[2]; unidad = $_[3]; timestamp = [string]$_[4]; valor_esperado = $_[5]; origen = ''; valor_lectura = ''; procedencia = 'inventada' } })
            Csv (Join-Path $s 'persistido.csv') @($e | ForEach-Object { [pscustomobject]@{ fuente = $_[0]; activo = $_[1]; variable = $_[2]; unidad = $_[3]; timestamp = [string]$_[4]; estado = $_[6] } })
            $ci = @(
                [pscustomobject]@{ componente = 'adaptador-mqtt-01'; stream = ''; campo = 'arranque'; valor = '7' }
                [pscustomobject]@{ componente = 'adaptador-mqtt-01'; stream = ''; campo = 'descartadas'; valor = '0' }
                [pscustomobject]@{ componente = 'adaptador-modbus-01'; stream = ''; campo = 'arranque'; valor = '8' }
                [pscustomobject]@{ componente = 'adaptador-modbus-01'; stream = ''; campo = 'descartadas'; valor = '0' }
                [pscustomobject]@{ componente = 'adaptador-modbus-01'; stream = ''; campo = 'rechazadas'; valor = '0' }
                [pscustomobject]@{ componente = 'adaptador-modbus-01'; stream = ''; campo = 'leidas'; valor = '0' }
                [pscustomobject]@{ componente = 'persistencia'; stream = 'telemetria'; campo = 'arranque'; valor = '9' }
                [pscustomobject]@{ componente = 'persistencia'; stream = 'telemetria'; campo = 'reentregas'; valor = '0' }
            )
            Csv (Join-Path $s 'contadores-inicio.csv') $ci
            Csv (Join-Path $s 'contadores-fin.csv') @($ci | ForEach-Object {
                $v = $_.valor
                if ($_.componente -eq 'adaptador-mqtt-01' -and $_.campo -eq 'descartadas') { $v = '1' }
                if ($_.componente -eq 'adaptador-modbus-01' -and $_.campo -eq 'rechazadas') { $v = '1' }
                if ($_.componente -eq 'adaptador-modbus-01' -and $_.campo -eq 'leidas') { $v = '29' }
                if ($_.componente -eq 'persistencia' -and $_.campo -eq 'reentregas') { $v = '4' }
                [pscustomobject]@{ componente = $_.componente; stream = $_.stream; campo = $_.campo; valor = $v }
            })
            # Una respuesta Modbus completa (40 registros) y una de 4 registros.
            $reg = @(0..39 | ForEach-Object { [pscustomobject]@{ captura_ns = '0'; hora_captura = ''; trama = '10'; conexion = '0'; transaccion = '1'; trama_pedido = '9'; direccion = [string]$_; valor = '0' } })
            $reg += @(0..3 | ForEach-Object { [pscustomobject]@{ captura_ns = '0'; hora_captura = ''; trama = '12'; conexion = '0'; transaccion = '2'; trama_pedido = '11'; direccion = [string]$_; valor = '0' } })
            Csv (Join-Path $s 'registros-modbus.csv') $reg
            Escribir (Join-Path $s 'captura-adaptador-modbus.txt') "datos inventados para la prueba`ncompleta: si`n"
            # Milisegundos con decimal: con double, $ns / 1e6 puede quedar apenas
            # debajo del entero (resolución de 256 ns cerca de 1,8e18) y Floor
            # le resta un milisegundo según el instante de la corrida.
            $docker = { param($ns) [DateTimeOffset]::FromUnixTimeMilliseconds([int64][Math]::Floor([decimal]$ns / [decimal]1000000)).UtcDateTime.ToString('yyyy-MM-ddTHH:mm:ss.fff', $Invariante) + '000000Z' }
            Escribir (Join-Path $s 'persistencia-corrida.log') ((& $docker (S 50)) + " 2026/11/30 10:00:00 telemetria: escritura fallida, 1 mensajes quedan para reentrega: error anterior al corte`n" +
                (& $docker (S 101)) + " 2026/11/30 10:00:00 telemetria: escritura fallida, 3 mensajes quedan para reentrega: error inventado posterior al corte`n")
            $s
        }
        $sub = Preparar-Analisis 'analizar' 'falta'
        $codigo = Correr $sub 'analizar-corte' 'analizar-corte.ps1' @('-Carpeta', $sub, '-Proyecto', $proyecto)
        Prueba 'analizar-corte: sobrantes de otro activo y fuera del rango esperado, identidad en dos series, tramos, vaciado, balances y primer fallo' {
            Igual $codigo 0 'código'
            $txt = Join-Path $sub 'analisis-corte.txt'
            Igual (Linea $txt 'estado:') 'estado: observado' 'estado'
            Igual (Linea $txt 'puntos sobrantes') 'puntos sobrantes (en la ventana y fuera del conjunto esperado): 2' 'sobrantes'
            $so = @(Import-Csv -LiteralPath (Join-Path $sub 'sobrantes.csv') -Encoding UTF8 | ForEach-Object { "$($_.activo)/$($_.valor)" })
            Igual ($so -join ' ') 'equipo-9/40 equipo-1/24' 'cuáles sobran'
            Igual (Linea $txt 'identidades con puntos') 'identidades con puntos en más de una serie: 1' 'varios puntos'
            Igual (Linea $txt 'comprobación cruzada') 'comprobación cruzada con persistido.csv: 0 identidades con otro estado' 'comprobación cruzada'
            Igual (Linea $txt 'tramo antes del corte, modbus-01:') 'tramo antes del corte, modbus-01: 1 de 1 correctas (100 %), falta 0, otros estados 0' 'tramo antes'
            Igual (Linea $txt 'tramo durante el corte, modbus-01:') 'tramo durante el corte, modbus-01: 1 de 2 correctas (50 %), falta 1, otros estados 0' 'tramo durante'
            Igual (Linea $txt 'tramo después del restablecimiento, mqtt-01:') 'tramo después del restablecimiento, mqtt-01: 1 de 2 correctas (50 %), falta 1, otros estados 0' 'tramo después'
            Empieza (Linea $txt 'vaciado de adaptador-mqtt-01:') 'vaciado de adaptador-mqtt-01: vació (dos últimas muestras anteriores al restablecimiento: 5 y 3, mismo arranque); máximo de pendientes 5;' 'vaciado mqtt'
            Contiene (Linea $txt 'ventana:') "a $(Hora-De-Ns (S 400));" 'fin de la ventana en el cierre guardado'
            Igual (Linea $txt 'duración efectiva del corte:') 'duración efectiva del corte: 100 s (de la orden del corte a la orden de restablecimiento; la pedida está en corrida-corte.txt)' 'duración'
            if (@(Get-Content -LiteralPath $txt -Encoding UTF8 | Where-Object { $_.StartsWith('escritura tardía') }).Count -ne 0) { throw 'informó la escritura tardía en una detención' }
            Contiene (Linea $txt 'vaciado de adaptador-mqtt-01:') '(10000 ms desde la orden de restablecimiento)' 'ms del vaciado'
            Igual (Linea $txt 'vaciado de adaptador-modbus-01:') 'vaciado de adaptador-modbus-01: sin pendientes al ordenar el restablecimiento (última muestra anterior en 0); máximo de pendientes 30' 'vaciado modbus: un 30 durante el corte que vuelve a 0 no es un vaciado'
            Igual (Linea $txt 'tramo antes del corte, mqtt-01:') 'tramo antes del corte, mqtt-01: 0 de 0 correctas (sin denominador), falta 0, otros estados 0' 'tramo sin denominador'
            Igual (Linea $txt 'MQTT:') 'MQTT: 1 identidades faltantes; incremento de descartadas del adaptador: 1 (las cantidades coinciden; el contador no dice cuáles)' 'MQTT'
            Igual (Linea $txt 'Modbus:') 'Modbus: 1 respuestas completas y exitosas en la red del adaptador (1 otras), 30 lecturas (30 por respuesta); identidades correctas 2 + descartadas 0 + rechazadas 1 = 3 (no coincide con las lecturas de la red); incremento de leidas del adaptador 29' 'Modbus'
            Contiene (Linea $txt 'primer fallo de escritura') '(1000 ms desde la orden del corte): escritura fallida, 3 mensajes quedan para reentrega: error inventado posterior al corte' 'primer fallo'
            $gz = @(Get-ChildItem -LiteralPath (Join-Path $sub 'influx-telemetria') -Filter 'consulta-*.json.gz')
            if ($gz.Count -lt 1) { throw 'no guardó las respuestas de la consulta completa' }
        }
        # Otra ventana (W0 una hora antes) para el vaciado con un reinicio y sin
        # muestras posteriores, en una pausa.
        $W0 = $W0 - 3600000000000
        Escribir-Puntos @(
            "telemetria,activo=equipo-1,fuente=modbus-01,unidad=°C,variable=temperatura valor=23.5 $(S 50)"
            "telemetria,activo=equipo-1,fuente=modbus-01,unidad=K,variable=temperatura valor=296.65 $(S 50)"
            "telemetria,activo=equipo-1,fuente=modbus-01,unidad=°C,variable=temperatura valor=23.6 $(S 150)"
            "telemetria,activo=compresor-1,fuente=mqtt-01,unidad=kPa,variable=presion valor=125 $(S 250)"
            "contadores,componente=adaptador-mqtt-01 pendientes=4i,arranque=7i $(S 180)"
            "contadores,componente=adaptador-mqtt-01 pendientes=4i,arranque=7i $(S 190)"
            "contadores,componente=adaptador-mqtt-01 pendientes=0i,arranque=9i $(S 205)"
            "contadores,componente=adaptador-modbus-01 pendientes=6i,arranque=8i $(S 180)"
            "contadores,componente=adaptador-modbus-01 pendientes=6i,arranque=8i $(S 190)"
        )
        $sub = Preparar-Analisis 'analizar-vaciado-pausa' 'falta' 'docker compose pause influxdb'
        $codigo = Correr $sub 'analizar-corte' 'analizar-corte.ps1' @('-Carpeta', $sub, '-Proyecto', $proyecto)
        Prueba 'analizar-corte: un reinicio del adaptador no es vaciado, sin muestras posteriores es sin observación, y en una pausa la escritura tardía queda indeterminada con lo que sí se acredita' {
            Igual $codigo 0 'código'
            $txt = Join-Path $sub 'analisis-corte.txt'
            Empieza (Linea $txt 'vaciado de adaptador-mqtt-01:') 'vaciado de adaptador-mqtt-01: no es vaciado: el adaptador se reinició antes de observar el 0 (arranque 7 antes' 'reinicio'
            Igual (Linea $txt 'vaciado de adaptador-modbus-01:') 'vaciado de adaptador-modbus-01: sin observación (ninguna muestra posterior a la orden de restablecimiento; dos últimas anteriores: 6 y 6); máximo de pendientes 6' 'sin posteriores'
            Igual (Linea $txt 'escritura tardía (pausa):') 'escritura tardía (pausa): indeterminada con esta instrumentación (no se activa el log HTTP de InfluxDB). Lo que se acredita:' 'escritura tardía'
            Contiene (Linea $txt '   timeout:') '(1000 ms desde la orden del corte)' 'timeout'
            Igual (Linea $txt '   aumento de reentregas') '   aumento de reentregas de la persistencia: 4' 'reentregas'
            Contiene (Linea $txt '   primer 204 posterior:') '(1000 ms desde la orden de restablecimiento)' '204'
            Igual (Linea $txt '   identidades correctas con un solo punto:') '   identidades correctas con un solo punto: 2; con más de un punto: 1; sobrantes: 0' 'un punto'
        }
        $W0 = $W0 + 3600000000000

        # Vaciado, misma regla para las dos fuentes. La barra es la orden de
        # restablecimiento (W0 + 200 s), en otra ventana (W0 dos horas antes):
        #   Modbus 0 -> 30 | 0: el 30 aislado puede ser una consulta en curso;
        #     no hay tiempo de vaciado.
        #   MQTT 8 -> 15 | 4 -> 0: muestras cada 10 s y el mismo arranque; el
        #     vaciado es el 0, a los 15 s de la orden. Valores menores que 30:
        #     la regla no depende del tamaño de una consulta.
        $W0 = $W0 - 7200000000000
        Escribir-Puntos @(
            "telemetria,activo=equipo-1,fuente=modbus-01,unidad=°C,variable=temperatura valor=23.5 $(S 50)"
            "telemetria,activo=equipo-1,fuente=modbus-01,unidad=K,variable=temperatura valor=296.65 $(S 50)"
            "telemetria,activo=equipo-1,fuente=modbus-01,unidad=°C,variable=temperatura valor=23.6 $(S 150)"
            "telemetria,activo=compresor-1,fuente=mqtt-01,unidad=kPa,variable=presion valor=125 $(S 250)"
            "contadores,componente=adaptador-modbus-01 pendientes=0i,arranque=8i $(S 180)"
            "contadores,componente=adaptador-modbus-01 pendientes=30i,arranque=8i $(S 190)"
            "contadores,componente=adaptador-modbus-01 pendientes=0i,arranque=8i $(S 205)"
            "contadores,componente=adaptador-mqtt-01 pendientes=8i,arranque=7i $(S 180)"
            "contadores,componente=adaptador-mqtt-01 pendientes=15i,arranque=7i $(S 190)"
            "contadores,componente=adaptador-mqtt-01 pendientes=4i,arranque=7i $(S 205)"
            "contadores,componente=adaptador-mqtt-01 pendientes=0i,arranque=7i $(S 215)"
        )
        $sub = Preparar-Analisis 'analizar-vaciado-dos-muestras' 'falta'
        $codigo = Correr $sub 'analizar-corte' 'analizar-corte.ps1' @('-Carpeta', $sub, '-Proyecto', $proyecto)
        $txt = Join-Path $sub 'analisis-corte.txt'
        Prueba 'analizar-corte, vaciado 0 -> 30 | 0: un 30 aislado (una consulta en curso) deja el tiempo de vaciado vacío' {
            Igual $codigo 0 'código'
            Igual (Linea $txt 'vaciado de adaptador-modbus-01:') 'vaciado de adaptador-modbus-01: sin tiempo: una sola muestra positiva antes del restablecimiento (30); puede ser una consulta en curso; máximo de pendientes 30' 'línea'
            $v = @(Import-Csv -LiteralPath (Join-Path $sub 'vaciado-adaptadores.csv') -Encoding UTF8 | Where-Object { $_.componente -ceq 'adaptador-modbus-01' })
            Igual "[$($v[0].desde_orden_de_restablecimiento_ms)]" '[]' 'tiempo vacío'
        }
        Prueba 'analizar-corte, vaciado 8 -> 15 | 4 -> 0: muestras regulares del mismo arranque dan el tiempo desde la orden hasta el 0 (15000 ms)' {
            Igual $codigo 0 'código'
            Igual (Linea $txt 'vaciado de adaptador-mqtt-01:') ("vaciado de adaptador-mqtt-01: vació (dos últimas muestras anteriores al restablecimiento: 8 y 15, mismo arranque); máximo de pendientes 15; primera en 0 $(Hora-De-Ns (S 215)) (15000 ms desde la orden de restablecimiento)") 'línea'
            $v = @(Import-Csv -LiteralPath (Join-Path $sub 'vaciado-adaptadores.csv') -Encoding UTF8 | Where-Object { $_.componente -ceq 'adaptador-mqtt-01' })
            Igual $v[0].desde_orden_de_restablecimiento_ms '15000' 'tiempo'
        }
        $W0 = $W0 + 7200000000000
        $sub = Preparar-Analisis 'analizar-discrepancia' 'correcta'
        $codigo = Correr $sub 'analizar-corte' 'analizar-corte.ps1' @('-Carpeta', $sub, '-Proyecto', $proyecto)
        Prueba 'analizar-corte: una identidad que persistido.csv da correcta y la consulta completa no encuentra deja el resultado INCONCLUSO' {
            Igual $codigo 0 'código'
            Igual (Linea (Join-Path $sub 'analisis-corte.txt') 'estado:') 'estado: INCONCLUSO: 1 identidades con otro estado en la consulta completa' 'estado'
            $d = @(Import-Csv -LiteralPath (Join-Path $sub 'discrepancias-persistido.csv') -Encoding UTF8)
            Igual "$($d[0].persistido) $($d[0].consulta_completa)" 'correcta falta' 'discrepancia'
        }

        # metricas-del-corte con datos inventados. M0 es la hora de la lista de
        # la captura; el corte va de M0 + 12 s a M0 + 40 s.
        $M0 = (Ns-Ahora) - 2000000000000
        function T([int]$Segundos) { $M0 + [int64]$Segundos * 1000000000 }
        $sub = Subcarpeta 'metricas'
        Escribir (Join-Path $sub 'metricas-bus-info.txt') "datos inventados para la prueba`nlista: $(Hora-De-Ns $M0) (primera muestra)`nfin: $(Hora-De-Ns (T 70))`ncompleta: si`n"
        Csv (Join-Path $sub 'corte.csv') @([pscustomobject]@{ instante = Hora-De-Ns (T 12); instante_ns = [string](T 12); paso = 'Orden del corte'; detalle = 'datos inventados' })
        Csv (Join-Path $sub 'hitos.csv') @([pscustomobject]@{ instante = Hora-De-Ns (T 40); desde_orden_ms = '0'; hito = 'Orden de restablecimiento'; evidencia = ''; detalle = 'datos inventados' })
        $bus = @()
        foreach ($t in 2, 12, 22, 52, 62) { $bus += '{"medicion":"contadores","etiquetas":{"componente":"adaptador-modbus-01"},"enteros":{"arranque":5,"leidas":' + $t + '},"timestamp":' + (T $t) + '}' }
        $bus += '{"medicion":"contadores","etiquetas":{"componente":"persistencia","stream":"telemetria"},"enteros":{"arranque":6,"escritos":10},"timestamp":' + (T 5) + '}'
        $bus += '{"medicion":"contadores","etiquetas":{"componente":"nucleo"},"enteros":{"arranque":7,"recibidas":1},"timestamp":' + (T 15) + '}'
        $bus += '{"medicion":"nats","enteros":{"conexiones":4},"reales":{"cpu":1.25},"timestamp":' + (T 30) + '}'
        Escribir (Join-Path $sub 'metricas-bus.txt') (($bus -join "`n") + "`n")
        $lineas = @()
        foreach ($t in 2, 12, 22, 52, 62) { $lineas += "contadores,componente=adaptador-modbus-01 arranque=5i,leidas=${t}i $(T $t)" }
        $lineas += "contadores,componente=persistencia,stream=telemetria arranque=6i,escritos=11i $(T 5)"
        $lineas += "contadores,componente=nucleo arranque=7i,recibidas=2i $(T 25)"
        $lineas += "nats conexiones=4i,cpu=1.25 $(T 30)"
        Escribir-Puntos $lineas
        Csv (Join-Path $sub 'streams.csv') @(
            [pscustomobject]@{ hora = Hora-De-Ns (T 0); stream = 'TELEMETRIA'; mensajes = '0'; bytes = '0'; max_bytes = '67108864'; primera_secuencia = '0'; ultima_secuencia = '0' }
            [pscustomobject]@{ hora = Hora-De-Ns (T 0); stream = 'METRICAS'; mensajes = '1'; bytes = '300'; max_bytes = '16777216'; primera_secuencia = '1'; ultima_secuencia = '1' }
            [pscustomobject]@{ hora = Hora-De-Ns (T 30); stream = 'METRICAS'; mensajes = '9'; bytes = '2700'; max_bytes = '16777216'; primera_secuencia = '1'; ultima_secuencia = '9' }
            [pscustomobject]@{ hora = Hora-De-Ns (T 60); stream = 'METRICAS'; mensajes = '0'; bytes = '0'; max_bytes = '16777216'; primera_secuencia = '10'; ultima_secuencia = '9' }
        )
        $ci = @('adaptador-modbus-01', 'adaptador-mqtt-01', 'nucleo') | ForEach-Object { [pscustomobject]@{ componente = $_; stream = ''; campo = 'arranque'; valor = '1' }; [pscustomobject]@{ componente = $_; stream = ''; campo = 'metricas_no_publicadas'; valor = '0' } }
        $ci += [pscustomobject]@{ componente = 'persistencia'; stream = 'telemetria'; campo = 'arranque'; valor = '1' }
        $ci += [pscustomobject]@{ componente = 'persistencia'; stream = 'telemetria'; campo = 'metricas_no_publicadas'; valor = '0' }
        Csv (Join-Path $sub 'contadores-inicio.csv') $ci
        Csv (Join-Path $sub 'contadores-fin.csv') @($ci | ForEach-Object { $v = $_.valor; if ($_.componente -eq 'nucleo' -and $_.campo -eq 'metricas_no_publicadas') { $v = '1' }; [pscustomobject]@{ componente = $_.componente; stream = $_.stream; campo = $_.campo; valor = $v } })
        # METRICAS vacío y su consumidor, sin nada que confirmar: el cierre se
        # alcanza.
        NatsBox @('stream', 'add', 'METRICAS', '--subjects', 'metricas.>', '--storage', 'file', '--defaults') | Out-Null
        NatsBox @('consumer', 'add', 'METRICAS', 'persistencia-metricas', '--pull', '--ack', 'explicit', '--defaults') | Out-Null
        $codigo = Correr $sub 'metricas-del-corte' 'metricas-del-corte.ps1' @('-Carpeta', $sub, '-Proyecto', $proyecto)
        Prueba 'metricas-del-corte: coincidencias, solo en el bus, campos distintos, solo en InfluxDB, ausentes por serie en toda la ventana, ausentes del corte por su instante, ocupación de los dos streams y no publicadas' {
            Igual $codigo 0 'código'
            $txt = Join-Path $sub 'metricas-corte.txt'
            Igual (Linea $txt 'estado:') 'estado: observado' 'estado'
            Igual (Linea $txt '1. ') '1. muestras en el bus: 8 (repetidas en el bus: 0); en InfluxDB con el mismo timestamp y los mismos valores: 6' 'coincidencias'
            Empieza (Linea $txt '   solo en el bus:') '   solo en el bus: 1; pendientes: 0; campos distintos: 1; solo en InfluxDB (entre' 'diferencias'
            Contiene (Linea $txt '   solo en el bus:') '): 1' 'solo en InfluxDB'
            Igual (Linea $txt 'cierre de METRICAS:') 'cierre de METRICAS: alcanzado (piso de persistencia-metricas 0, última secuencia 0)' 'cierre de METRICAS'
            # Hueco de T 22 a T 52: ausentes en T 32 y T 42, y solo T 32 cae en el
            # corte (de T 12 a T 40).
            Igual (Linea $txt '   adaptador-modbus-01|:') ('   adaptador-modbus-01|: 5 muestras de ' + (Hora-De-Ns (T 2)) + ' a ' + (Hora-De-Ns (T 62)) + ', 1 huecos, 2 ausentes, 0 reinicios; durante el corte 2 muestras y 1 ausentes') 'serie con hueco'
            # Una sola muestra en T 5 y nada hasta el final de la ventana (T 65):
            # ausentes en T 15 a T 55, tres en el corte.
            Igual (Linea $txt '   persistencia|telemetria:') ('   persistencia|telemetria: 1 muestras de ' + (Hora-De-Ns (T 5)) + ' a ' + (Hora-De-Ns (T 5)) + ', 1 huecos, 5 ausentes, 0 reinicios; durante el corte 0 muestras y 3 ausentes') 'deja de publicar'
            Igual (Linea $txt '   adaptador-mqtt-01|:') '   adaptador-mqtt-01|: sin muestras en la ventana, 6 ausentes; durante el corte 2 ausentes' 'serie esperada sin muestras'
            Igual (Linea $txt '   persistencia|metricas:') '   persistencia|metricas: sin muestras en la ventana, 6 ausentes; durante el corte 2 ausentes' 'otra serie esperada sin muestras'
            $d = @(Import-Csv -LiteralPath (Join-Path $sub 'metricas-comparacion.csv') -Encoding UTF8 | Where-Object { $_.diferencia -eq 'campos distintos' })
            Igual $d[0].detalle 'escritos bus 10 InfluxDB 11' 'campo distinto'
            Contiene (Linea $txt '   METRICAS:') 'inicial 300 B (1 mensajes), máximo 2700 B' 'METRICAS'
            Igual (Linea $txt '   incremento de metricas_no_publicadas:') '   incremento de metricas_no_publicadas: adaptador-modbus-01 0; adaptador-mqtt-01 0; nucleo 1; persistencia|telemetria 0' 'no publicadas'
            if (@(Get-ChildItem -LiteralPath (Join-Path $sub 'influx-metricas') -Filter '*.json.gz').Count -lt 1) { throw 'no guardó las respuestas' }
        }
        # El mismo caso con un mensaje sin confirmar en METRICAS y sin
        # TELEMETRIA en streams.csv: lo que está solo en el bus queda pendiente.
        $sub2 = Subcarpeta 'metricas-pendiente'
        foreach ($n in 'metricas-bus-info.txt', 'corte.csv', 'hitos.csv', 'metricas-bus.txt', 'contadores-inicio.csv', 'contadores-fin.csv') { Copy-Item -LiteralPath (Join-Path $sub $n) -Destination $sub2 }
        Csv (Join-Path $sub2 'streams.csv') @(Import-Csv -LiteralPath (Join-Path $sub 'streams.csv') -Encoding UTF8 | Where-Object { $_.stream -ceq 'METRICAS' })
        NatsBox @('pub', 'metricas.prueba-pendiente', 'muestra sin confirmar') | Out-Null
        $codigo = Correr $sub2 'metricas-del-corte' 'metricas-del-corte.ps1' @('-Carpeta', $sub2, '-Proyecto', $proyecto, '-EsperaCierreSegundos', '3')
        Prueba 'metricas-del-corte: sin el cierre de METRICAS, lo que está solo en el bus queda pendiente; sin TELEMETRIA en /jsz, no es observado' {
            Igual $codigo 0 'código'
            $txt = Join-Path $sub2 'metricas-corte.txt'
            Igual (Linea $txt 'cierre de METRICAS:') 'cierre de METRICAS: no alcanzado en 3 s (piso 0, última secuencia 1)' 'cierre'
            Empieza (Linea $txt '   solo en el bus:') '   solo en el bus: 0; pendientes: 1;' 'pendiente'
            Igual (Linea $txt 'estado:') 'estado: INCONCLUSO: sin observación de TELEMETRIA en streams.csv; 1 muestras del bus pendientes: METRICAS sin confirmar hasta su última secuencia' 'estado'
        }
    } finally {
        if ($Parte -ne 'escala') { Limpiar }
    }
}

# ---------------------------------------------------------------------------
# Orquestador con docker run fallido para tshark (código 125), de forma
# determinista: el stack real en un proyecto descartable y corrida-corte.ps1
# con -LimiteTshark 1m, que Docker rechaza siempre. Comprueba que la corrida
# llega al cierre sin cortarse, conserva el pcap, deja la decodificación
# pendiente con el diagnóstico del 125 (no un OOM), termina INCONCLUSO con
# código 2 sin publicar el porcentaje, y que el pcap se decodifica después.
if ($Parte -eq 'todo' -or $Parte -eq 'orquestador') {
    $proyectoOrq = 'prueba-a12-orquestador-125'
    $ocupados = @(docker ps --filter publish=8086 -q) + @(docker ps --filter publish=8222 -q) | Where-Object { $_ }
    if ($ocupados.Count -gt 0) { throw 'Los puertos 8086 u 8222 están en uso: bajar el entorno principal y los ensayos antes de esta parte' }
    $sub = Subcarpeta 'orquestador-docker-run-125'
    try {
        $previoLimite = $env:COMPOSE_PARALLEL_LIMIT
        $env:COMPOSE_PARALLEL_LIMIT = '1'
        $salidaUp = Ejecutar-Nativo { docker compose -p $proyectoOrq up -d --build --wait }
        $codigoUp = $LASTEXITCODE
        $env:COMPOSE_PARALLEL_LIMIT = $previoLimite
        Escribir (Join-Path $sub 'compose-up.txt') (($salidaUp -join "`n") + "`n")
        if ($codigoUp -ne 0) { throw "docker compose up del proyecto $proyectoOrq falló (código $codigoUp)" }
        $corrida = Join-Path $sub 'corrida'
        New-Item -ItemType Directory -Path $corrida | Out-Null
        $codigo = Correr $sub 'corrida-corte' 'corrida-corte.ps1' @('-Carpeta', $corrida, '-Proyecto', $proyectoOrq, '-Modo', 'detener',
            '-SegundosAntes', '15', '-SegundosCorte', '10', '-SegundosDespues', '15', '-PlazoHitosSegundos', '60', '-DrenajeMaximoSegundos', '60', '-LimiteTshark', '1m')
        $c1 = Correr $sub 'decodificar' 'decodificar-captura.ps1' @('-Carpeta', $corrida, '-Servicio', 'nucleo')
        Prueba 'corrida-corte con docker run fallido para tshark (código 125): llega al cierre, conserva el pcap, decodificación pendiente con el diagnóstico del 125, INCONCLUSO con código 2 y sin porcentaje; el pcap se decodifica después' {
            Igual $codigo 2 'código del orquestador'
            Empieza (Linea (Join-Path $corrida 'corrida-corte.txt') 'resultado:') 'resultado: INCONCLUSO: decodificación pendiente de captura-nucleo.txt' 'resultado'
            $d = Linea (Join-Path $corrida 'captura-nucleo.txt') 'decodificacion:'
            Contiene $d 'docker run no pudo arrancar el contenedor de tshark (código 125 de docker run' 'diagnóstico'
            if ($d.Contains('OOMKilled=true')) { throw "se informó como OOM: $d" }
            if (-not (Test-Path -LiteralPath (Join-Path $corrida 'captura-nucleo.pcap.gz'))) { throw 'no quedó el pcap' }
            foreach ($n in 'porcentaje.txt', 'persistido.csv', 'analisis-corte.txt') { if (Test-Path -LiteralPath (Join-Path $corrida $n)) { throw "publicó $n" } }
            Igual (Linea (Join-Path $corrida 'cierre-guardado.txt') 'cierre:') 'cierre: alcanzado' 'cierre guardado'
            Igual $c1 0 'código de decodificar-captura'
            Igual (Linea (Join-Path $corrida 'decodificacion-nucleo.txt') 'completa:') 'completa: si' 'decodificación posterior'
            $l = @(Import-Csv -LiteralPath (Join-Path $corrida 'lecturas-nucleo.csv') -Encoding UTF8)
            if ($l.Count -lt 1) { throw 'la decodificación posterior no dio lecturas' }
        }
    } catch {
        $resultados.Add("FALLA orquestador con docker run fallido ($($_.Exception.Message))")
    } finally {
        $env:COMPOSE_PARALLEL_LIMIT = $previoLimite
        Ejecutar-Nativo { docker compose -p $proyectoOrq down -v } | Out-Null
    }
}

# ---------------------------------------------------------------------------
# Escala: una corrida de 60 min tiene unas 240.000 lecturas. Se arma un pcap
# sintético con esa cantidad de POST /lecturas en una conexión, se mide tshark
# con la misma decodificación que capturar-red (dos pasadas) y se corren
# porcentaje-persistido y analizar-corte sobre los puntos correspondientes.
if ($Parte -eq 'escala') {
    $medidas = New-Object 'System.Collections.Generic.List[string]'
    function Mide([string]$Texto) { $medidas.Add("MIDE  $Texto"); $resultados.Add("MIDE  $Texto") }
    # Corre un script en otro PowerShell y registra su tiempo y su memoria pico
    # (PeakWorkingSet64, leído mientras corre).
    function Medir-Script([string]$Sub, [string]$Nombre, [string]$Script, [string[]]$Argumentos) {
        $inicio = Get-Date
        $p = Start-Process powershell.exe -ArgumentList (@('-NoProfile', '-File', (Join-Path $PSScriptRoot $Script)) + $Argumentos) `
            -RedirectStandardOutput (Join-Path $Sub "salida-$Nombre.txt") -RedirectStandardError (Join-Path $Sub "errores-$Nombre.txt") -PassThru -WindowStyle Hidden
        [void]$p.Handle
        $pico = 0
        while (-not $p.HasExited) {
            try { $p.Refresh(); if ($p.PeakWorkingSet64 -gt $pico) { $pico = $p.PeakWorkingSet64 } } catch { }
            Start-Sleep -Milliseconds 500
        }
        $p.WaitForExit()
        Mide "$Nombre ($Script): $([Math]::Round(((Get-Date) - $inicio).TotalSeconds, 1)) s, memoria pico de PowerShell $([Math]::Round($pico / 1MB)) MiB, código $($p.ExitCode)"
        if ($p.ExitCode -ne 0) { throw "$Script terminó con código $($p.ExitCode): $(Leer-Compartido (Join-Path $Sub "errores-$Nombre.txt"))" }
    }
    try {
        $sub = Subcarpeta 'escala'
        Escribir (Join-Path $sub 'LEEME.txt') "Prueba de escala: datos inventados para la prueba (pcap sintético y puntos escritos a mano). No es un ensayo.`n"
        # Lecturas de modbus-01: una consulta cada 0,5 s con las 30 variables,
        # timestamps que terminan antes de ahora.
        $consultas = [int][Math]::Ceiling($LecturasEscala / 30)
        $base = (Ns-Ahora) - [int64]$consultas * 500000000 - 600000000000
        $mapeo = Leer-Mapeo (Join-Path $PSScriptRoot '..\config\mapeos')
        $origenes = @($mapeo['modbus-01'].Keys | Sort-Object { [int]($_ -replace 'holding:', '') })
        $rutaPcap = Join-Path $sub 'captura-nucleo.pcap'
        $inicio = Get-Date
        $fs = [IO.File]::Create($rutaPcap)
        $w = New-Object IO.BinaryWriter($fs)
        $w.Write([uint32]2712847316); $w.Write([uint16]2); $w.Write([uint16]4)
        $w.Write([int32]0); $w.Write([uint32]0); $w.Write([uint32]65535); $w.Write([uint32]1)
        $cabeceraEth = [byte[]](2, 0, 0, 0, 0, 1, 2, 0, 0, 0, 0, 2, 8, 0)
        $ipOrigen = [Net.IPAddress]::Parse('10.0.0.2').GetAddressBytes(); $ipDestino = [Net.IPAddress]::Parse('10.0.0.1').GetAddressBytes()
        $seq = [uint32]1000
        $puntos = New-Object 'System.Collections.Generic.List[string]'
        $n = 0
        for ($q = 0; $q -lt $consultas -and $n -lt $LecturasEscala; $q++) {
            $ts = $base + [int64]$q * 500000000
            foreach ($o in $origenes) {
                if ($n -ge $LecturasEscala) { break }
                $n += 1
                $crudo = 100 + ($q % 50)
                $cuerpo = '{"fuente":"modbus-01","origen":"' + $o + '","valor":' + $crudo + ',"timestamp":' + $ts + '}'
                $datos = [Text.Encoding]::ASCII.GetBytes("POST /lecturas HTTP/1.1`r`nHost: nucleo:8080`r`nUser-Agent: Go-http-client/1.1`r`nContent-Length: $($cuerpo.Length)`r`nContent-Type: application/json`r`nAccept-Encoding: gzip`r`n`r`n$cuerpo")
                $total = 40 + $datos.Length
                $w.Write([uint32](1795700000 + [int]($q / 2))); $w.Write([uint32](($q % 2) * 500000 + ($n % 30))); $w.Write([uint32](14 + $total)); $w.Write([uint32](14 + $total))
                $w.Write($cabeceraEth)
                $w.Write([byte[]](0x45, 0, [byte]($total -shr 8), [byte]($total -band 255), 0, 0, 0x40, 0, 64, 6, 0, 0)); $w.Write($ipOrigen); $w.Write($ipDestino)
                $w.Write([byte[]](0x9c, 0x40, 0x1f, 0x90, [byte](($seq -shr 24) -band 255), [byte](($seq -shr 16) -band 255), [byte](($seq -shr 8) -band 255), [byte]($seq -band 255), 0, 0, 0, 1, 0x50, 0x18, 0xff, 0xff, 0, 0, 0, 0))
                $w.Write($datos)
                $seq = [uint32](([int64]$seq + $datos.Length) % 4294967296)
                $e = $mapeo['modbus-01'][$o]
                $puntos.Add("telemetria,activo=$($e.activo),fuente=modbus-01,unidad=$($e.unidad),variable=$($e.variable) valor=$(Texto-Real ($crudo * $e.factor + $e.desplazamiento)) $ts")
            }
        }
        $w.Flush(); $fs.Dispose()
        Mide "pcap sintético: $n lecturas en una conexión, $([Math]::Round((Get-Item -LiteralPath $rutaPcap).Length / 1MB, 1)) MiB, armado en $([Math]::Round(((Get-Date) - $inicio).TotalSeconds, 1)) s"

        # tshark con la misma decodificación que Lecturas-De-Pcap, con time -v
        # para la memoria residente máxima y el uso máximo del cgroup (que
        # incluye la caché de páginas del archivo leído).
        $imagen = Preparar-Captura
        $campos = @('frame.number', 'frame.time_epoch', 'tcp.stream', 'tcp.len', 'tcp.analysis.lost_segment', 'tcp.reassembled_in', 'http.request', 'http.request.method', 'http.request.uri', 'http.file_data')
        $e = ($campos | ForEach-Object { "-e $_" }) -join ' '
        # Con el mismo límite que Correr-Tshark ($LimiteTshark, sin swap), y se
        # registra si Docker lo detuvo por falta de memoria.
        Mide "memoria libre antes de tshark: $(Memoria-Libre)"
        $inicio = Get-Date
        $nombreTshark = 'a12-tshark-escala'
        try {
            $salida = @(Ejecutar-Nativo { docker run --name $nombreTshark --memory $LimiteTshark --memory-swap $LimiteTshark -v "${sub}:/captura" --entrypoint sh $imagen -c "/usr/bin/time -v tshark -2 -n -r /captura/captura-nucleo.pcap -d tcp.port==8080,http -T fields -E separator=/t -E occurrence=a -E aggregator=, $e > /captura/tshark-salida.tsv 2> /captura/tshark-errores.txt; echo codigo=`$?; cat /sys/fs/cgroup/memory/memory.max_usage_in_bytes" })
            $oomTshark = (Ejecutar-Nativo { docker inspect -f '{{.State.OOMKilled}}' $nombreTshark }) -join ''
        } finally { Ejecutar-Nativo { docker rm -f $nombreTshark } | Out-Null }
        $segundos = [Math]::Round(((Get-Date) - $inicio).TotalSeconds, 1)
        $errores = [IO.File]::ReadAllText((Join-Path $sub 'tshark-errores.txt'))
        $rss = [regex]::Match($errores, 'Maximum resident set size \(kbytes\): (\d+)').Groups[1].Value
        Escribir (Join-Path $sub 'tshark-medicion.txt') ("salida: $($salida -join ' | ')`n`n$errores")
        Mide "tshark -2 sobre $n lecturas: $segundos s con el arranque del contenedor, memoria residente máxima $([Math]::Round([int64]$rss / 1024)) MiB, uso máximo del cgroup $([Math]::Round([int64]$salida[-1] / 1MB)) MiB (con caché de páginas), $($salida[0]), límite $LimiteTshark sin swap, OOMKilled $oomTshark"
        Remove-Item -LiteralPath (Join-Path $sub 'tshark-salida.tsv')

        # Decodificación completa (Lecturas-De-Pcap: tshark y PowerShell), en
        # otro PowerShell para medir su memoria. El decodificador es un script
        # de esta prueba, que queda en la subcarpeta.
        $decodificador = Join-Path $sub 'decodificar.ps1'
        [IO.File]::WriteAllText($decodificador, @'
param([string]$Comun, [string]$Pcap, [string]$Csv)
. $Comun
$d = Lecturas-De-Pcap $Pcap 8080
$d.lecturas | Export-Csv -LiteralPath $Csv -NoTypeInformation -Encoding UTF8
"lecturas $($d.lecturas.Count), problemas $($d.problemas.Count), tramas $($d.tramas), tshark: $($d.tshark)"
'@, (New-Object Text.UTF8Encoding($true)))
        $inicio = Get-Date
        $p = Start-Process powershell.exe -ArgumentList @('-NoProfile', '-File', $decodificador, '-Comun', (Join-Path $PSScriptRoot 'comun.ps1'), '-Pcap', $rutaPcap, '-Csv', (Join-Path $sub 'lecturas-nucleo.csv')) `
            -RedirectStandardOutput (Join-Path $sub 'salida-decodificar.txt') -RedirectStandardError (Join-Path $sub 'errores-decodificar.txt') -PassThru -WindowStyle Hidden
        [void]$p.Handle
        $pico = 0
        while (-not $p.HasExited) { try { $p.Refresh(); if ($p.PeakWorkingSet64 -gt $pico) { $pico = $p.PeakWorkingSet64 } } catch { }; Start-Sleep -Milliseconds 500 }
        $p.WaitForExit()
        $resumen = (Leer-Compartido (Join-Path $sub 'salida-decodificar.txt')).Trim()
        Mide "Lecturas-De-Pcap (tshark y PowerShell) sobre $n lecturas: $([Math]::Round(((Get-Date) - $inicio).TotalSeconds, 1)) s, memoria pico de PowerShell $([Math]::Round($pico / 1MB)) MiB, $resumen"
        if ($resumen -notlike "lecturas $n, problemas 0,*") { throw "la decodificación no dio $n lecturas sin problemas: $resumen $(Leer-Compartido (Join-Path $sub 'errores-decodificar.txt'))" }
        $gz = Comprimir $rutaPcap
        Mide "pcap comprimido: $([Math]::Round((Get-Item -LiteralPath $gz).Length / 1MB, 1)) MiB"
        Escribir (Join-Path $sub 'captura-nucleo.txt') "servicio: nucleo (datos inventados para la prueba de escala)`ninicio: $(Hora-De-Ns ($base - 1000000000)) (orden de arranque)`ncompleta: si`n"

        # Puntos en InfluxDB y el cierre que exige porcentaje-persistido: un
        # simulador detenido, un adaptador con pendientes en 0 y el stream
        # confirmado.
        $inicio = Get-Date
        Escribir-Puntos $puntos.ToArray()
        Mide "escritura de $($puntos.Count) puntos en InfluxDB de prueba: $([Math]::Round(((Get-Date) - $inicio).TotalSeconds, 1)) s"
        NatsBox @('stream', 'add', 'TELEMETRIA', '--subjects', 'telemetria.>', '--storage', 'file', '--defaults') | Out-Null
        NatsBox @('consumer', 'add', 'TELEMETRIA', 'persistencia', '--pull', '--ack', 'explicit', '--defaults') | Out-Null
        [void](Juguete 'simulador-modbus' @() $alpine @('true'))
        Start-Sleep -Seconds 2
        [void](Juguete 'adaptador-modbus' @() $alpine @('sleep', '3600'))
        Start-Sleep -Seconds 1
        Escribir-Puntos @("contadores,componente=adaptador-modbus-01 pendientes=0i,arranque=1i $(Ns-Ahora)")
        Medir-Script $sub 'porcentaje' 'porcentaje-persistido.ps1' @('-Carpeta', $sub, '-Proyecto', $proyecto, '-EsperaMaximaSegundos', '10')
        Mide "porcentaje: $((Linea (Join-Path $sub 'porcentaje.txt') 'total:'))"

        # analizar-corte con un corte inventado en el medio de la ventana.
        Csv (Join-Path $sub 'linea-de-tiempo.csv') @([pscustomobject]@{ hora = Hora-De-Ns ($base - 1000000000); ns = [string]($base - 1000000000); evento = 'Inicio de la ventana'; detalle = 'datos inventados para la prueba de escala' })
        $medio = $base + [int64]$consultas * 250000000
        Csv (Join-Path $sub 'corte.csv') @([pscustomobject]@{ instante = Hora-De-Ns $medio; instante_ns = [string]$medio; paso = 'Orden del corte'; detalle = 'datos inventados' })
        Csv (Join-Path $sub 'hitos.csv') @([pscustomobject]@{ instante = Hora-De-Ns ($medio + 600000000000); desde_orden_ms = '0'; hito = 'Orden de restablecimiento'; evidencia = ''; detalle = 'datos inventados' })
        $ci = @([pscustomobject]@{ componente = 'adaptador-modbus-01'; stream = ''; campo = 'arranque'; valor = '1' }, [pscustomobject]@{ componente = 'adaptador-modbus-01'; stream = ''; campo = 'descartadas'; valor = '0' })
        Csv (Join-Path $sub 'contadores-inicio.csv') $ci
        Csv (Join-Path $sub 'contadores-fin.csv') $ci
        Medir-Script $sub 'analizar-corte' 'analizar-corte.ps1' @('-Carpeta', $sub, '-Proyecto', $proyecto)
        $idx = @(Import-Csv -LiteralPath (Join-Path $sub 'influx-telemetria.csv') -Encoding UTF8)
        $crudos = ($idx | ForEach-Object { [int64]$_.bytes_sin_comprimir } | Measure-Object -Sum).Sum
        $comprimidos = (Get-ChildItem -LiteralPath (Join-Path $sub 'influx-telemetria') -Filter 'consulta-*.json.gz' | Measure-Object -Property Length -Sum).Sum
        $mayor = ($idx | ForEach-Object { [int64]$_.bytes_sin_comprimir } | Measure-Object -Maximum).Maximum
        Mide "respuestas crudas de la consulta completa: $($idx.Count) consultas, $([Math]::Round($crudos / 1MB, 1)) MiB sin comprimir (la mayor $([Math]::Round($mayor / 1MB, 1)) MiB), $([Math]::Round($comprimidos / 1MB, 1)) MiB comprimidas"
        Mide "analizar-corte: $((Linea (Join-Path $sub 'analisis-corte.txt') 'estado:')); $((Linea (Join-Path $sub 'analisis-corte.txt') 'puntos sobrantes'))"
    } catch {
        $resultados.Add("FALLA escala ($($_.Exception.Message))")
    } finally {
        Limpiar
    }
}

$resultados | Set-Content -LiteralPath $rutaResultados -Encoding UTF8
$resultados
$fallas = @($resultados | Where-Object { $_.StartsWith('FALLA') }).Count
"$($resultados.Count) casos, $fallas fallas"
if ($fallas -gt 0) { exit 1 }
