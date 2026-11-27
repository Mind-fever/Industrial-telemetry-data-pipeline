# Traza de una temperatura Modbus del escenario 1 de A11, del registro al
# punto en InfluxDB: respuesta Modbus en el simulador (capturar-red.ps1), lectura
# que entra al núcleo (capturar-red.ps1), evento en el bus (nats sub, con su
# Nats-Msg-Id) y punto en InfluxDB, con el mapeo que montó el núcleo. Se guarda
# junto a la evidencia porque es como se armó esta traza; usa los scripts del
# paso 1 (scripts/, commit 2c47235).
#
#   .\traza-modbus.ps1 -Carpeta <subcarpeta nueva> -Mapeos C:\Repos\Industrial-telemetry-data-pipeline\config\mapeos
param(
    [Parameter(Mandatory)] [string]$Carpeta,
    [Parameter(Mandatory)] [string]$Mapeos,
    [string]$Proyecto = 'ensayo-a11',
    [string]$Scripts = 'C:\Repos\Industrial-telemetry-data-pipeline-main\scripts'
)
. (Join-Path $Scripts 'comun.ps1')
Comprobar-Carpeta $Carpeta
$natsBox = 'natsio/nats-box:0.20.1@sha256:dd57687c32199867bfc42823e935174f37754a4281de957d6717469948b5b18b'
$rutaEventos = Archivo $Carpeta 'eventos-bus.txt'
$rutaResumen = Archivo $Carpeta 'resumen.txt'
$rutaMapeo = Archivo $Carpeta 'mapeo-aplicado.txt'

# 1. Las dos capturas, en paralelo, y la espera de sus archivos de lista.
function Lanzar([string]$Servicio) {
    $p = Start-Process powershell.exe -ArgumentList @('-NoProfile', '-File', (Join-Path $Scripts 'capturar-red.ps1'), '-Carpeta', $Carpeta, '-Proyecto', $Proyecto, '-Servicio', $Servicio, '-DuracionSegundos', '20') `
        -RedirectStandardOutput (Join-Path $Carpeta "salida-capturar-red-$Servicio.txt") -RedirectStandardError (Join-Path $Carpeta "errores-capturar-red-$Servicio.txt") -PassThru -WindowStyle Hidden
    [void]$p.Handle
    $p
}
$procesos = @{ 'nucleo' = (Lanzar 'nucleo'); 'simulador-modbus' = (Lanzar 'simulador-modbus') }
foreach ($s in $procesos.Keys) {
    $lista = Join-Path $Carpeta "captura-$s-lista.txt"
    $limite = (Get-Date).AddSeconds(90)
    while (-not (Test-Path -LiteralPath $lista)) {
        if ($procesos[$s].HasExited) { throw "capturar-red $s terminó antes de quedar lista (código $($procesos[$s].ExitCode))" }
        if ((Get-Date) -gt $limite) { throw "capturar-red $s no quedó lista en 90 s" }
        Start-Sleep -Milliseconds 200
    }
}

# 2. Eventos del bus: suscripción común a telemetria.modbus-01, 90 mensajes
# (tres consultas de 30 variables), con sus encabezados. La suscripción común
# ve lo que se publica en el subject sin consumir del stream.
$inicioBus = Hora
$eventos = @(Ejecutar-Nativo { docker run --rm --network "${Proyecto}_interna" $natsBox nats -s nats://nats:4222 sub telemetria.modbus-01 --count 90 })
Exigir-Exito 'nats sub'
[IO.File]::WriteAllLines($rutaEventos, [string[]](@("suscripción desde $inicioBus, nats-box 0.20.1") + $eventos), (New-Object Text.UTF8Encoding($false)))

foreach ($s in $procesos.Keys) {
    $procesos[$s].WaitForExit()
    if ($procesos[$s].ExitCode -ne 0) { throw "capturar-red $s terminó con código $($procesos[$s].ExitCode)" }
    $completa = Get-Content -LiteralPath (Join-Path $Carpeta "captura-$s.txt") -Encoding UTF8 | Where-Object { $_.StartsWith('completa: ') }
    if ($completa -cne 'completa: si') { throw "La captura de $s no está completa: $completa" }
}

# 3. Una identidad de holding:0 que esté en la captura del núcleo y en el bus.
$porId = @{}
for ($i = 0; $i -lt $eventos.Count; $i++) {
    if ($eventos[$i] -cmatch '\ANats-Msg-Id: (?<id>\S+)\z') { $porId[$Matches.id] = $eventos[$i + 2] }
}
$lecturas = @(Import-Csv -LiteralPath (Join-Path $Carpeta 'lecturas-nucleo.csv') -Encoding UTF8 | Where-Object { $_.fuente -ceq 'modbus-01' -and $_.origen -ceq 'holding:0' })
$elegida = $lecturas | Where-Object { $porId.ContainsKey("modbus-01:equipo-1:temperatura:$($_.timestamp)") } | Select-Object -First 1
if (-not $elegida) { throw 'Ninguna lectura de holding:0 de la captura del núcleo aparece en los eventos del bus' }
$ts = [int64]$elegida.timestamp
$id = "modbus-01:equipo-1:temperatura:$ts"
$evento = $porId[$id] | ConvertFrom-Json

# 4. La respuesta Modbus de esa consulta: la última respuesta con el registro 0
# capturada antes del timestamp, que el adaptador pone al recibir la respuesta.
$respuesta = @(Import-Csv -LiteralPath (Join-Path $Carpeta 'registros-modbus.csv') -Encoding UTF8 |
    Where-Object { $_.direccion -eq '0' -and [int64]$_.captura_ns -le $ts } | Sort-Object { [int64]$_.captura_ns }) | Select-Object -Last 1
if (-not $respuesta) { throw "No hay una respuesta Modbus con el registro 0 capturada antes de $ts" }
$crudo = [int]$respuesta.valor
$int16 = $crudo
if ($crudo -ge 32768) { $int16 = $crudo - 65536 }

# 5. El mapeo que montó el núcleo y el punto en InfluxDB.
$m = (Leer-Mapeo $Mapeos)['modbus-01']['holding:0']
$lineaMapeo = @(Get-Content -LiteralPath (Join-Path $Mapeos 'modbus-01.yaml') -Encoding UTF8 | Where-Object { $_ -like '*"holding:0"*' })
[IO.File]::WriteAllLines($rutaMapeo, [string[]](@("archivo: $(Join-Path $Mapeos 'modbus-01.yaml')") + $lineaMapeo), (New-Object Text.UTF8Encoding($false)))
$esperado = $int16 * $m.factor + $m.desplazamiento
$serie = @(Consultar-Influx "SELECT valor FROM telemetria WHERE fuente='modbus-01' AND activo='equipo-1' AND variable='temperatura' AND time = $ts GROUP BY unidad")
if ($serie.Count -ne 1 -or -not $serie[0] -or @($serie[0].values).Count -ne 1) { throw "Se esperaba un solo punto en $ts y hay $($serie.Count) series" }
$punto = [pscustomobject]@{ timestamp = [int64]$serie[0].values[0][0]; valor = [double]$serie[0].values[0][1]; unidad = $serie[0].tags.unidad }

$controles = @(
    @('el registro, leído como int16, es el valor de la lectura', ([double]$int16 -eq (Leer-Numero $elegida.valor 'lectura'))),
    @('el evento tiene el activo, la variable y la unidad del mapeo', ($evento.activo -ceq $m.activo -and $evento.variable -ceq $m.variable -and $evento.unidad -ceq $m.unidad)),
    @('el evento tiene el valor esperado (registro x factor + desplazamiento)', ([Math]::Abs([double]$evento.valor - $esperado) -le 1e-9 * [Math]::Max(1, [Math]::Abs($esperado)))),
    @('el timestamp no cambia entre la lectura, el evento y el punto', ([int64]$elegida.timestamp -eq [int64]$evento.timestamp -and $punto.timestamp -eq $ts)),
    @('el punto tiene el valor y la unidad del evento', ([Math]::Abs($punto.valor - [double]$evento.valor) -le 1e-9 * [Math]::Max(1, [Math]::Abs($esperado)) -and $punto.unidad -ceq $evento.unidad))
)
$texto = @(
    "traza de una temperatura Modbus, escenario 1 (solo Modbus)"
    "calculada: $(Hora)"
    ""
    "1. respuesta Modbus en el simulador: transacción $($respuesta.transaccion), conexión $($respuesta.conexion), trama $($respuesta.trama) (pedido en la trama $($respuesta.trama_pedido)), capturada a las $($respuesta.hora_captura)"
    "   registro 0 = $crudo (16 bits sin signo) = $int16 como int16 (config/adaptadores/modbus-01.yaml: direccion 0, tipo int16)"
    "2. lectura que entra al núcleo, capturada a las $($elegida.hora_captura): fuente $($elegida.fuente), origen $($elegida.origen), valor $($elegida.valor), timestamp $($elegida.timestamp) ($(Hora-De-Ns $ts))"
    "   el adaptador puso el timestamp $([Math]::Round(($ts - [int64]$respuesta.captura_ns) / 1e6, 3).ToString($Invariante)) ms después de la respuesta capturada en el simulador"
    "3. mapeo aplicado: $($lineaMapeo[0].Trim())"
    "   valor esperado: $int16 x $(Texto-Real $m.factor) + $(Texto-Real $m.desplazamiento) = $(Texto-Real $esperado) $($m.unidad)"
    "4. evento en el bus, Nats-Msg-Id $id"
    "   $($porId[$id])"
    "5. punto en InfluxDB: telemetria, fuente modbus-01, activo equipo-1, variable temperatura, unidad $($punto.unidad), valor $(Texto-Real $punto.valor), timestamp $($punto.timestamp)"
    ""
) + @($controles | ForEach-Object { $estado = 'NO coincide'; if ($_[1]) { $estado = 'coincide' }; "${estado}: $($_[0])" })
[IO.File]::WriteAllLines($rutaResumen, [string[]]$texto, (New-Object Text.UTF8Encoding($false)))
$texto
if (@($controles | Where-Object { -not $_[1] }).Count -gt 0) { exit 1 }
