# Tres casos MQTT controlados del paso 4 de A11, corridos después de la
# corrida de 10 minutos, con los simuladores detenidos, para que no se mezclen
# con la ventana medida. Se guarda junto a la evidencia porque es como se
# hicieron los casos; usa los scripts del paso 1 (scripts/, commit 2c47235).
#
#   ejemplo-a5           el payload de A5, 5.6, tal cual: presion_bar y
#                        en_marcha, sin temperatura_c (el adaptador la espera
#                        y la rechaza localmente)
#   ejemplo-a5-repetido  el mismo payload otra vez (una reentrega QoS 1), con
#                        -RepeticionDe: el núcleo la recibe y JetStream la
#                        reconoce como duplicada (Nats-Msg-Id, ventana de 2 min)
#   timestamp-invalido   timestamp sin zona horaria: el adaptador rechaza los
#                        tres campos y no envía nada
#
# Lo que tiene que quedar: los dos puntos de A5 (125 kPa y 1, en
# 1794830400250000000) correctos y una sola vez cada uno; cuatro lecturas en
# la entrada del núcleo, todas con ese timestamp; el núcleo con 4 recibidas, 2
# publicadas y 2 duplicadas más; el adaptador MQTT con 5 rechazadas más (una
# por cada publicación de A5 y tres por el timestamp inválido).
#
#   .\casos-mqtt.ps1 -Carpeta <esta carpeta>
param(
    [Parameter(Mandatory)] [string]$Carpeta,
    [string]$Proyecto = 'ensayo-a11',
    [string]$Repositorio = 'C:\Repos\Industrial-telemetry-data-pipeline'
)
$Scripts = Join-Path $Repositorio 'scripts'
. (Join-Path $Scripts 'comun.ps1')
Comprobar-Carpeta $Carpeta
Comprobar-Puertos $Proyecto
$rutaBitacora = Archivo $Carpeta 'bitacora.txt'
$rutaResumen = Archivo $Carpeta 'casos-resumen.txt'
function Anotar([string]$Texto) {
    $linea = "$(Hora) $Texto"
    Add-Content -LiteralPath $rutaBitacora -Value $linea -Encoding UTF8
    $linea
}
function Script([string]$Nombre, [string[]]$Argumentos) {
    $salida = Ejecutar-Nativo { powershell.exe -NoProfile -File (Join-Path $Scripts $Nombre) @Argumentos }
    $codigo = $LASTEXITCODE
    Anotar "$Nombre terminó con código ${codigo}: $(@($salida) -join ' | ')"
    if ($codigo -ne 0) { throw "$Nombre terminó con código $codigo" }
}

foreach ($s in 'simulador-modbus', 'simulador-mqtt') {
    if ((Contenedor $Proyecto $s).State.Running) { throw "El $s está corriendo: los casos se corren con los simuladores detenidos" }
}
Anotar 'inicio de los casos, con los dos simuladores detenidos'
Script 'contadores.ps1' @('-Carpeta', $Carpeta, '-Proyecto', $Proyecto, '-Momento', 'inicio')

function Lanzar([string]$Nombre, [string[]]$Argumentos, [string]$Base) {
    $p = Start-Process powershell.exe -ArgumentList (@('-NoProfile', '-File', (Join-Path $Scripts $Nombre)) + $Argumentos) `
        -RedirectStandardOutput (Join-Path $Carpeta "salida-$Base.txt") -RedirectStandardError (Join-Path $Carpeta "errores-$Base.txt") -PassThru -WindowStyle Hidden
    [void]$p.Handle
    $p
}
$capturas = [ordered]@{
    'captura-nucleo-lista.txt' = (Lanzar 'capturar-red.ps1' @('-Carpeta', $Carpeta, '-Proyecto', $Proyecto, '-Servicio', 'nucleo', '-DuracionSegundos', '60') 'capturar-red-nucleo')
    'mqtt-broker-lista.txt' = (Lanzar 'capturar-mqtt.ps1' @('-Carpeta', $Carpeta, '-Proyecto', $Proyecto, '-DuracionSegundos', '60') 'capturar-mqtt')
}
foreach ($lista in $capturas.Keys) {
    $limite = (Get-Date).AddSeconds(90)
    while (-not (Test-Path -LiteralPath (Join-Path $Carpeta $lista))) {
        if ($capturas[$lista].HasExited) { throw "La captura de $lista terminó antes de quedar lista (código $($capturas[$lista].ExitCode))" }
        if ((Get-Date) -gt $limite) { throw "La captura de $lista no quedó lista en 90 s" }
        Start-Sleep -Milliseconds 200
    }
    Anotar "$lista`: $(Get-Content -LiteralPath (Join-Path $Carpeta $lista) -Encoding UTF8)"
}

$a5 = '{"ts":"2026-11-16T09:00:00.250-03:00","presion_bar":1.25,"en_marcha":true}'
$invalido = '{"ts":"2026-11-16 09:00:00","presion_bar":1.25,"en_marcha":true}'
$publicar = Join-Path $Scripts 'publicar-mqtt.ps1'
foreach ($caso in @(@('ejemplo-a5', $a5, ''), @('ejemplo-a5-repetido', $a5, 'ejemplo-a5'), @('timestamp-invalido', $invalido, ''))) {
    $salida = & $publicar -Carpeta $Carpeta -Proyecto $Proyecto -Nombre $caso[0] -Topic 'planta/linea1/compresor-2' -Payload $caso[1] -RepeticionDe $caso[2]
    Anotar "publicar-mqtt $($caso[0]): $salida"
    Start-Sleep -Seconds 3
}

foreach ($lista in $capturas.Keys) {
    $p = $capturas[$lista]
    if (-not $p.WaitForExit(300000)) { Stop-Process -Id $p.Id -Force; throw "La captura de $lista no terminó en 300 s y se detuvo por su PID ($($p.Id))" }
    Anotar "terminó la captura de $lista con código $($p.ExitCode)"
    if ($p.ExitCode -ne 0) { throw "La captura de $lista terminó con código $($p.ExitCode)" }
}

Script 'porcentaje-persistido.ps1' @('-Carpeta', $Carpeta, '-Proyecto', $Proyecto)
# Los componentes publican contadores cada 10 s: se espera una muestra
# posterior a la última publicación.
Start-Sleep -Seconds 15
Script 'contadores.ps1' @('-Carpeta', $Carpeta, '-Proyecto', $Proyecto, '-Momento', 'fin')

# Controles.
function Valor($Filas, [string]$Componente, [string]$Campo) {
    $f = @($Filas | Where-Object { $_.componente -ceq $Componente -and $_.campo -ceq $Campo })
    if ($f.Count -ne 1) { throw "Sin observación de $Campo de $Componente" }
    [int64]$f[0].valor
}
$ini = @(Import-Csv -LiteralPath (Join-Path $Carpeta 'contadores-inicio.csv') -Encoding UTF8)
$fin = @(Import-Csv -LiteralPath (Join-Path $Carpeta 'contadores-fin.csv') -Encoding UTF8)
$controles = New-Object 'System.Collections.Generic.List[object]'
function Control([string]$Que, [bool]$Ok) { $controles.Add([pscustomobject]@{ que = $Que; ok = $Ok }) }
$texto = New-Object 'System.Collections.Generic.List[string]'
$texto.Add('tres casos MQTT controlados, con los simuladores detenidos')
$texto.Add("calculado: $(Hora)")
foreach ($c in 'nucleo', 'adaptador-mqtt-01') {
    Control "$c no se reinició entre las dos muestras de contadores" ((Valor $ini $c 'arranque') -eq (Valor $fin $c 'arranque'))
}
$d = @{}
foreach ($par in @(@('nucleo', 'recibidas'), @('nucleo', 'publicadas'), @('nucleo', 'duplicadas'), @('nucleo', 'rechazadas'), @('adaptador-mqtt-01', 'recibidos'), @('adaptador-mqtt-01', 'enviadas'), @('adaptador-mqtt-01', 'rechazadas'))) {
    $d["$($par[0]).$($par[1])"] = (Valor $fin $par[0] $par[1]) - (Valor $ini $par[0] $par[1])
    $texto.Add("diferencia de $($par[0]).$($par[1]): $($d["$($par[0]).$($par[1])"])")
}
$lecturas = @(Import-Csv -LiteralPath (Join-Path $Carpeta 'lecturas-nucleo.csv') -Encoding UTF8)
$texto.Add("lecturas a la entrada del núcleo: $($lecturas.Count) ($(@($lecturas | ForEach-Object { "$($_.origen)@$($_.timestamp)" }) -join ', '))")
$serie = @(Consultar-Influx "SELECT valor FROM telemetria WHERE fuente='mqtt-01' AND activo='compresor-2' AND time = 1794830400250000000 GROUP BY variable, unidad")
$puntos = @($serie | Where-Object { $_ } | ForEach-Object { $s = $_; $s.values | ForEach-Object { "$($s.tags.variable)=$(Texto-Real ([double]$_[1])) $($s.tags.unidad)" } })
$texto.Add("puntos en 1794830400250000000: $($puntos -join ', ')")
$estado = (Get-Content -LiteralPath (Join-Path $Carpeta 'porcentaje.txt') -Encoding UTF8 | Where-Object { $_.StartsWith('estado: ') })
$total = (Get-Content -LiteralPath (Join-Path $Carpeta 'porcentaje.txt') -Encoding UTF8 | Where-Object { $_.StartsWith('total: ') })
$texto.Add("porcentaje: $estado; $total")

Control 'ejemplo de A5: sus dos identidades están persistidas y correctas' ($estado -ceq 'estado: observado' -and $total -like 'total: 2 de 2 identidades esperadas, 100 %*')
Control 'ejemplo de A5: un solo punto por identidad, 125 kPa y 1' (($puntos | Sort-Object) -join ', ' -ceq 'en_marcha=1 1, presion=125 kPa')
Control 'repetido: el núcleo recibió 4 lecturas, todas con el timestamp de A5' ($lecturas.Count -eq 4 -and @($lecturas | Where-Object { $_.timestamp -ceq '1794830400250000000' }).Count -eq 4)
Control 'repetido: el núcleo publicó 2 y reconoció 2 como duplicadas (las dos de la repetición)' ($d['nucleo.recibidas'] -eq 4 -and $d['nucleo.publicadas'] -eq 2 -and $d['nucleo.duplicadas'] -eq 2 -and $d['nucleo.rechazadas'] -eq 0)
Control 'timestamp inválido: el adaptador no envió nada de ese payload y rechazó localmente sus tres campos (más uno por cada A5, sin temperatura_c)' ($d['adaptador-mqtt-01.recibidos'] -eq 3 -and $d['adaptador-mqtt-01.enviadas'] -eq 4 -and $d['adaptador-mqtt-01.rechazadas'] -eq 5)
$texto.Add('')
foreach ($c in $controles) { $e = 'NO coincide'; if ($c.ok) { $e = 'coincide' }; $texto.Add("${e}: $($c.que)") }
[IO.File]::WriteAllLines($rutaResumen, [string[]]$texto, (New-Object Text.UTF8Encoding($false)))
$texto
if (@($controles | Where-Object { -not $_.ok }).Count -gt 0) { exit 1 }
