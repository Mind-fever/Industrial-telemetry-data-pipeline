# Captura con tcpdump el tráfico de un contenedor del proyecto y lo decodifica
# con tshark (A11). Con -Servicio nucleo guarda cada lectura que entra al
# núcleo por POST /lecturas, tal como la mandó el adaptador (A4, 4.4; A5, 5.2).
# Con -Servicio simulador-modbus guarda cada registro de las respuestas Modbus
# que recibe el adaptador: el dato crudo antes de cualquier decodificación.
#
# tcpdump y tshark corren en contenedores aparte (scripts/captura/Dockerfile),
# fuera del middleware y sin límite. El de tcpdump comparte la red del
# contenedor observado: no cambia el camino del dato ni los contenedores del
# ensayo. Solo se guardan los segmentos TCP con datos.
#
# Archivos (<servicio> es nucleo o simulador-modbus):
#   captura-<servicio>-lista.txt la hora en que tcpdump empezó a escuchar. Lo
#                               anterior no queda capturado: un ensayo espera
#                               este archivo antes de generar datos
#   captura-<servicio>.pcap.gz  la captura completa, comprimida (Wireshark la abre)
#   captura-<servicio>.txt      herramienta, versiones, filtro, horas, estadísticas
#                               de tcpdump, resumen y "completa: si" o "completa: no"
#   lecturas-nucleo.csv         (nucleo) una fila por lectura, con su hora de captura
#   registros-modbus.csv        (simulador-modbus) una fila por registro de cada respuesta
#   problemas-<servicio>.csv    (si hay) lo que impide afirmar que se vio todo
#
# Bloquea durante la captura: para usarlo en paralelo con otra cosa, lanzarlo
# con Start-Process -PassThru y esperar o detener ese PID.
#
#   .\scripts\capturar-red.ps1 -Carpeta $c -Proyecto ensayo-a11 -Servicio nucleo -DuracionSegundos 600
param(
    [Parameter(Mandatory)] [string]$Carpeta,
    [Parameter(Mandatory)] [string]$Proyecto,
    [Parameter(Mandatory)] [ValidateSet('nucleo', 'simulador-modbus')] [string]$Servicio,
    [Parameter(Mandatory)] [ValidateRange(1, 86400)] [int]$DuracionSegundos
)
. $PSScriptRoot\comun.ps1
Comprobar-Carpeta $Carpeta

$c = Contenedor $Proyecto $Servicio
if (-not $c.State.Running) { throw "El servicio $Servicio del proyecto $Proyecto no está corriendo" }

# El núcleo escucha en 8080 dentro de la red y el simulador Modbus en 5020
# (docker-compose.yml). En el núcleo alcanza con lo que entra; en el simulador
# hacen falta los dos sentidos, para unir cada respuesta con su pedido.
if ($Servicio -eq 'nucleo') { $puerto = 8080; $sentido = "tcp dst port $puerto"; $salida = 'lecturas-nucleo.csv' }
else { $puerto = 5020; $sentido = "tcp port $puerto"; $salida = 'registros-modbus.csv' }
$filtro = "$sentido and (((ip[2:2] - ((ip[0]&0xf)<<2)) - ((tcp[12]&0xf0)>>2)) != 0)"

$nombre = "captura-$Servicio"
$rutaPcap = Archivo $Carpeta "$nombre.pcap"
[void](Archivo $Carpeta "$nombre.pcap.gz")
$rutaLista = Archivo $Carpeta "$nombre-lista.txt"
$rutaInfo = Archivo $Carpeta "$nombre.txt"
$rutaSalida = Archivo $Carpeta $salida
$rutaProblemas = Archivo $Carpeta "problemas-$Servicio.csv"

$imagen = Preparar-Captura
$idImagen = (docker image inspect -f '{{.Id}}' $imagen)
Exigir-Exito 'docker image inspect'
$version = (Ejecutar-Nativo { docker run --rm $imagen --version }) -join ' | '
Exigir-Exito 'tcpdump --version'
# La salida se lee entera antes de tomar la primera línea: Select-Object
# -First corta la tubería y termina el proceso antes de tiempo.
$versionTshark = @(Ejecutar-Nativo { docker run --rm --entrypoint tshark $imagen --version })
Exigir-Exito 'tshark --version'
$versionTshark = $versionTshark[0]

# La carpeta de la corrida se monta en el contenedor de captura para que
# tcpdump escriba ahí el pcap. -U escribe cada paquete apenas llega, -p no
# pone la interfaz en modo promiscuo y -s 0 guarda el paquete entero. El
# contenedor corre en segundo plano para poder leer su salida mientras
# captura: la captura está lista recién cuando tcpdump escribe "listening on".
$absoluta = (Resolve-Path -LiteralPath $Carpeta).Path
$contenedorCaptura = "a11-captura-$Proyecto-$Servicio"
$inicio = Hora
Ejecutar-Nativo {
    docker run -d --name $contenedorCaptura --network "container:$($c.Id)" -v "${absoluta}:/captura" --entrypoint timeout $imagen `
        -s INT $DuracionSegundos tcpdump -i eth0 -p -n -s 0 -U -w "/captura/$nombre.pcap" $filtro
} | Out-Null
Exigir-Exito "docker run del contenedor de captura $contenedorCaptura"
try {
    $lista = $null
    $limite = (Get-Date).AddSeconds(30)
    while (-not $lista -and (Get-Date) -lt $limite) {
        $log = (Ejecutar-Nativo { docker logs $contenedorCaptura }) -join "`n"
        if ($log -match 'listening on ') { $lista = Hora; break }
        $estado = (docker inspect -f '{{.State.Running}}' $contenedorCaptura)
        if ($estado -ne 'true') { throw "tcpdump terminó antes de empezar a escuchar: $log" }
        Start-Sleep -Milliseconds 200
    }
    if (-not $lista) { throw 'tcpdump no empezó a escuchar en 30 s' }
    Set-Content -LiteralPath $rutaLista -Value "lista: $lista" -Encoding UTF8
    "Captura de $Servicio lista a las $lista"

    $codigo = [int](docker wait $contenedorCaptura)
    Exigir-Exito 'docker wait del contenedor de captura'
    $tcpdump = @(Ejecutar-Nativo { docker logs $contenedorCaptura })
} finally {
    Ejecutar-Nativo { docker rm -f $contenedorCaptura } | Out-Null
}
$fin = Hora

# Al recibir la señal, tcpdump escribe sus estadísticas por la salida de
# errores. Sin ellas no se sabe si el kernel descartó paquetes.
$estadistica = @{}
foreach ($l in $tcpdump) {
    if ($l -match '^(\d+) packets? captured') { $estadistica.capturados = [int64]$Matches[1] }
    if ($l -match '^(\d+) packets? received by filter') { $estadistica.recibidos = [int64]$Matches[1] }
    if ($l -match '^(\d+) packets? dropped by kernel') { $estadistica.descartados = [int64]$Matches[1] }
}

$problemas = New-Object 'System.Collections.Generic.List[string]'
if ($codigo -ne 0) { $problemas.Add("tcpdump terminó con código $codigo") }
if ($estadistica.Count -ne 3) { $problemas.Add('sin observación de las estadísticas de tcpdump') }
elseif ($estadistica.descartados -ne 0) { $problemas.Add("el kernel descartó $($estadistica.descartados) paquetes") }
if (-not (Test-Path -LiteralPath $rutaPcap)) { throw "tcpdump no dejó el archivo $rutaPcap (código $codigo): $($tcpdump -join ' | ')" }

if ($Servicio -eq 'nucleo') {
    $d = Lecturas-De-Pcap $rutaPcap $puerto
    $d.lecturas | Export-Csv -LiteralPath $rutaSalida -NoTypeInformation -Encoding UTF8
    if ($d.lecturas.Count -eq 0) { $problemas.Add('ninguna lectura capturada') }
    $decodificado = "tramas: $($d.tramas)`r`nlecturas: $($d.lecturas.Count)`r`nproblemas de decodificación: $($d.problemas.Count)"
} else {
    $d = Registros-Modbus-De-Pcap $rutaPcap $puerto
    $d.registros | Export-Csv -LiteralPath $rutaSalida -NoTypeInformation -Encoding UTF8
    if ($d.registros.Count -eq 0) { $problemas.Add('ningún registro capturado') }
    # El último pedido puede quedar sin respuesta si la captura terminó en el
    # medio: se informa, no invalida la captura.
    $decodificado = "tramas: $($d.tramas)`r`nregistros: $($d.registros.Count)`r`nproblemas de decodificación: $($d.problemas.Count)`r`npedidos sin respuesta al terminar: $($d.pedidos_sin_respuesta)"
}
if ($d.problemas.Count -gt 0) {
    $d.problemas | Export-Csv -LiteralPath $rutaProblemas -NoTypeInformation -Encoding UTF8
    $problemas.Add("$($d.problemas.Count) problemas de decodificación ($(@($d.problemas | ForEach-Object { $_.motivo } | Sort-Object -Unique) -join '; '))")
}
$rutaGz = Comprimir $rutaPcap

$completa = 'si'
if ($problemas.Count -gt 0) { $completa = 'no (' + ($problemas -join '; ') + ')' }
@(
    "servicio: $Servicio"
    "proyecto: $Proyecto"
    "contenedor observado: $($c.Id)"
    "contenedor de captura: $contenedorCaptura"
    "herramienta: tcpdump para capturar y tshark para decodificar, en contenedores aparte, fuera del middleware (scripts/captura/Dockerfile)"
    "imagen de captura: $imagen ($idImagen)"
    "version de tcpdump: $version"
    "version de tshark: $versionTshark"
    "interfaz: eth0 del contenedor observado"
    "filtro: $filtro"
    "inicio: $inicio (orden de arranque del contenedor de captura)"
    "lista: $lista (tcpdump empezó a escuchar; lo anterior no está en la captura)"
    "fin: $fin"
    "duracion pedida: $DuracionSegundos s"
    "codigo de salida: $codigo"
    "salida de tcpdump: $($tcpdump -join ' | ')"
    "paquetes capturados: $($estadistica.capturados)"
    "paquetes recibidos por el filtro: $($estadistica.recibidos)"
    "paquetes descartados por el kernel: $($estadistica.descartados)"
    $decodificado
    "pcap: $(Split-Path -Leaf $rutaGz)"
    "completa: $completa"
) | Set-Content -LiteralPath $rutaInfo -Encoding UTF8
"Captura de $Servicio en $Carpeta, completa: $completa"
