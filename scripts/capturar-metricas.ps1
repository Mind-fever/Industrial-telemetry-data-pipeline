# Registra las muestras de métricas que los componentes publican en el bus
# (metricas.>), para comparar después con lo que quedó en InfluxDB (A12;
# punto 4 de Román al aprobar A4: qué pasa con las métricas durante una caída
# de la base). Cada muestra lleva su propio timestamp (internal/metricas):
# con esta captura se puede afirmar que, al volver la base, ocupó su instante
# original, y no solo que hay un punto en ese lugar.
#
# Corre nats sub (nats-box, la misma imagen del perfil verificacion del
# compose) en un contenedor aparte que comparte la red del contenedor de NATS,
# fuera del middleware y sin límite. Es una suscripción simple, sin JetStream:
# recibe cada publicación aunque el stream la rechace, y no consume del
# stream METRICAS. Lo que se publicó antes de que la suscripción quedara lista
# no está en la captura.
#
# Archivos:
#   metricas-bus-lista.txt  la hora en que se vio la primera muestra. Los
#                           componentes publican cada 10 s: puede tardar eso
#   metricas-bus.txt        una línea por muestra, el JSON tal como se publicó
#   metricas-bus-info.txt   imagen, horas, código, muestras y "completa: si" o
#                           "completa: no (motivo)"
#
# Bloquea durante la captura: en paralelo, con Start-Process -PassThru.
#
#   .\scripts\capturar-metricas.ps1 -Carpeta $c -Proyecto ensayo-a12 -DuracionSegundos 600
param(
    [Parameter(Mandatory)] [string]$Carpeta,
    [Parameter(Mandatory)] [string]$Proyecto,
    [Parameter(Mandatory)] [ValidateRange(1, 86400)] [int]$DuracionSegundos
)
. $PSScriptRoot\comun.ps1
Comprobar-Carpeta $Carpeta
$nats = Contenedor $Proyecto 'nats'
if (-not $nats.State.Running) { throw "El servicio nats del proyecto $Proyecto no está corriendo" }

$rutaLista = Archivo $Carpeta 'metricas-bus-lista.txt'
$ruta = Archivo $Carpeta 'metricas-bus.txt'
$rutaInfo = Archivo $Carpeta 'metricas-bus-info.txt'
$crudo = Archivo $Carpeta 'metricas-bus.crudo'
$errores = Archivo $Carpeta 'metricas-bus.err'
$rutaCodigo = Archivo $Carpeta 'metricas-bus.codigo'

$natsBox = 'natsio/nats-box:0.20.1@sha256:dd57687c32199867bfc42823e935174f37754a4281de957d6717469948b5b18b'
$absoluta = (Resolve-Path -LiteralPath $Carpeta).Path
$nombre = "a12-metricas-$Proyecto"
$inicio = Hora
# --raw escribe solo el contenido de cada mensaje, uno por línea. timeout
# corta la suscripción al terminar el tiempo pedido.
Ejecutar-Nativo {
    docker run -d --name $nombre --network "container:$($nats.Id)" -v "${absoluta}:/captura" $natsBox `
        sh -c "timeout -s INT $DuracionSegundos nats -s nats://127.0.0.1:4222 sub 'metricas.>' --raw > /captura/metricas-bus.crudo 2> /captura/metricas-bus.err; echo `$? > /captura/metricas-bus.codigo"
} | Out-Null
Exigir-Exito "docker run del contenedor $nombre"
try {
    $lista = $null
    $limite = (Get-Date).AddSeconds(60)
    while (-not $lista -and (Get-Date) -lt $limite) {
        # nats sub tiene el archivo abierto: se lee en modo compartido.
        if ((Test-Path -LiteralPath $crudo) -and (Get-Item -LiteralPath $crudo).Length -gt 0) {
            $fs = New-Object IO.FileStream($crudo, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
            try { $texto = (New-Object IO.StreamReader($fs)).ReadToEnd() } finally { $fs.Dispose() }
            if ($texto.Contains("`n")) { $lista = Hora; break }
        }
        $estado = (docker inspect -f '{{.State.Running}}' $nombre)
        if ($estado -ne 'true') { throw "nats sub terminó antes de recibir una muestra: $(Get-Content -Raw -LiteralPath $errores -ErrorAction SilentlyContinue)" }
        Start-Sleep -Milliseconds 200
    }
    if (-not $lista) { throw 'La suscripción no recibió ninguna muestra en 60 s' }
    Set-Content -LiteralPath $rutaLista -Value "lista: $lista" -Encoding UTF8
    "Captura de métricas lista a las $lista"
    [void](docker wait $nombre)
    Exigir-Exito "docker wait del contenedor $nombre"
} finally {
    Ejecutar-Nativo { docker rm -f $nombre } | Out-Null
}
$fin = Hora

$codigo = $null
if (Test-Path -LiteralPath $rutaCodigo) { $codigo = ([IO.File]::ReadAllText($rutaCodigo)).Trim(); Remove-Item -LiteralPath $rutaCodigo }

# Cada línea tiene que ser una muestra: medición, timestamp entero y al menos
# un campo. La última puede quedar cortada si la señal llegó a mitad de una
# escritura: va a problemas como cualquier otra.
$validas = New-Object 'System.Collections.Generic.List[string]'
$problemas = New-Object 'System.Collections.Generic.List[string]'
$malas = 0
foreach ($l in [IO.File]::ReadAllLines($crudo, [Text.Encoding]::UTF8)) {
    if ($l -cmatch '\A\{"medicion":"[a-z_]+",.*"timestamp":\d+\}\z') { $validas.Add($l) } else { $malas += 1 }
}
[IO.File]::WriteAllLines($ruta, $validas, (New-Object Text.UTF8Encoding($false)))
$textoErrores = ([IO.File]::ReadAllText($errores, [Text.Encoding]::UTF8)).Trim()
# timeout -s INT termina nats sub con la señal, y nats sub sale con 130
# (128 + SIGINT, observado en la prueba de herramientas). Otro código quiere
# decir que terminó por otra causa antes del tiempo pedido. Cualquier texto en
# la salida de errores (una desconexión, un aviso de consumidor lento) deja la
# captura incompleta.
if ($null -eq $codigo) { $problemas.Add('sin observación del código de salida') }
elseif ($codigo -cne '130') { $problemas.Add("nats sub terminó con código $codigo, no por el tiempo pedido") }
if ($textoErrores) { $problemas.Add("salida de errores de nats sub: $($textoErrores -replace '\s+', ' ')") }
if ($malas -gt 0) { $problemas.Add("$malas líneas que no son una muestra") }
if ($validas.Count -eq 0) { $problemas.Add('ninguna muestra') }
Remove-Item -LiteralPath $crudo
Remove-Item -LiteralPath $errores

$completa = 'si'
if ($problemas.Count -gt 0) { $completa = 'no (' + ($problemas -join '; ') + ')' }
@(
    "proyecto: $Proyecto"
    "contenedor de NATS: $($nats.Id)"
    "herramienta: nats sub 'metricas.>' --raw en $natsBox, contenedor aparte en la red del de NATS, fuera del middleware"
    "inicio: $inicio (orden de arranque de la suscripción)"
    "lista: $lista (primera muestra recibida; lo anterior no está en la captura)"
    "fin: $fin"
    "duracion pedida: $DuracionSegundos s"
    "codigo de salida de nats sub: $codigo"
    "muestras: $($validas.Count)"
    "lineas que no son una muestra: $malas"
    "completa: $completa"
) | Set-Content -LiteralPath $rutaInfo -Encoding UTF8
"Captura de métricas en $Carpeta, $($validas.Count) muestras, completa: $completa"
