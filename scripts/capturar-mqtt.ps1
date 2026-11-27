# Registra lo que publica la fuente MQTT, suscripto al broker del entorno
# simulado (A11). Es lo que existe antes del adaptador: con esto, el conjunto
# esperado de la fuente MQTT no depende del middleware. El suscriptor corre
# dentro del contenedor de Mosquitto (mosquitto_sub, QoS 1), independiente del
# adaptador.
#
# Ver el proceso no prueba que la suscripción ya reciba. Por eso el script
# publica un mensaje testigo en un topic que cubre el filtro y que el
# adaptador no escucha ($TopicTestigo en comun.ps1), y la captura está lista
# recién cuando el testigo aparece capturado. Las líneas del testigo quedan en
# el archivo y porcentaje-persistido.ps1 las aparta.
#
# Archivos:
#   mqtt-broker-lista.txt  la hora en que se vio el testigo. Un ensayo espera
#                          este archivo antes de generar datos
#   mqtt-broker.txt        una línea por mensaje: llegada al suscriptor (s.ns
#                          Unix), topic y payload, como los imprime mosquitto_sub
#   mqtt-broker-info.txt   horas, filtro, código de salida, mensajes y
#                          "completa: si" o "completa: no"
#   mqtt-broker-otras.txt  (si hay) líneas que no tienen esa forma, por ejemplo
#                          un payload con saltos de línea
#
# Bloquea durante la captura: en paralelo, con Start-Process -PassThru.
#
#   .\scripts\capturar-mqtt.ps1 -Carpeta $c -Proyecto ensayo-a11 -DuracionSegundos 600
param(
    [Parameter(Mandatory)] [string]$Carpeta,
    [Parameter(Mandatory)] [string]$Proyecto,
    [Parameter(Mandatory)] [ValidateRange(1, 86400)] [int]$DuracionSegundos,
    # Los topics de los compresores. El healthcheck de Mosquitto publica en
    # 'salud', que queda afuera.
    [string]$Filtro = 'planta/linea1/#'
)
. $PSScriptRoot\comun.ps1
Comprobar-Carpeta $Carpeta
$c = Contenedor $Proyecto 'mosquitto'
if (-not $c.State.Running) { throw "El servicio mosquitto del proyecto $Proyecto no está corriendo" }

$ruta = Archivo $Carpeta 'mqtt-broker.txt'
$rutaLista = Archivo $Carpeta 'mqtt-broker-lista.txt'
$rutaInfo = Archivo $Carpeta 'mqtt-broker-info.txt'
$rutaOtras = Archivo $Carpeta 'mqtt-broker-otras.txt'

# mosquitto_sub corre en segundo plano dentro del contenedor y escribe en un
# archivo propio de esta captura; al terminar deja su código en otro archivo.
# %U es el instante de llegada en segundos y nanosegundos Unix. -W corta la
# suscripción a los N segundos: termina con "Timed out" y código 27.
$id = [Guid]::NewGuid().ToString('N')
$salidaSub = "/tmp/a11-sub-$id.txt"
$finSub = "/tmp/a11-sub-$id.fin"
$inicio = Hora
Ejecutar-Nativo {
    docker exec -d $c.Id sh -c "mosquitto_sub -V 5 -q 1 -t '$Filtro' -F '%U %t %p' -W $DuracionSegundos > $salidaSub 2>/tmp/a11-sub-$id.err; echo `$? > $finSub"
} | Out-Null
Exigir-Exito 'docker exec de mosquitto_sub'

# Testigo: se publica uno por segundo hasta verlo capturado (lo publicado
# antes de que la suscripción reciba se pierde, no hay que esperarlo).
$lista = $null
$limite = (Get-Date).AddSeconds(30)
$testigos = 0
while (-not $lista -and (Get-Date) -lt $limite) {
    $testigos += 1
    $marca = "testigo $id $testigos"
    Ejecutar-Nativo { docker exec $c.Id mosquitto_pub -V 5 -q 1 -t $TopicTestigo -m $marca } | Out-Null
    Exigir-Exito 'mosquitto_pub del testigo'
    Start-Sleep -Seconds 1
    $visto = (Ejecutar-Nativo { docker exec $c.Id sh -c "grep -c 'testigo $id ' $salidaSub" }) -join ''
    if ([int]("0" + ($visto -replace '\D', '')) -gt 0) { $lista = Hora }
}
if (-not $lista) { throw "La suscripción no recibió el testigo en 30 s ($testigos testigos publicados)" }
Set-Content -LiteralPath $rutaLista -Value "lista: $lista" -Encoding UTF8
"Captura MQTT lista a las $lista"

# Espera a que mosquitto_sub termine (el tiempo pedido más un margen).
$limite = (Get-Date).AddSeconds($DuracionSegundos + 60)
$codigo = $null
while ($null -eq $codigo -and (Get-Date) -lt $limite) {
    Start-Sleep -Seconds 1
    $texto = (Ejecutar-Nativo { docker exec $c.Id sh -c "cat $finSub 2>/dev/null" }) -join ''
    if ($texto -match '\A\s*(\d+)\s*\z') { $codigo = [int]$Matches[1] }
}
if ($null -eq $codigo) { throw 'mosquitto_sub no terminó en el tiempo pedido más 60 s' }
$fin = Hora

# La salida se copia byte por byte, sin pasar por la consola.
$temporal = Join-Path ([IO.Path]::GetTempPath()) "a11-sub-$id.txt"
Ejecutar-Nativo { docker cp "$($c.Id):$salidaSub" $temporal } | Out-Null
Exigir-Exito 'docker cp de la salida de mosquitto_sub'
$errores = (Ejecutar-Nativo { docker exec $c.Id sh -c "cat /tmp/a11-sub-$id.err" }) -join ' | '
Ejecutar-Nativo { docker exec $c.Id rm -f $salidaSub $finSub "/tmp/a11-sub-$id.err" } | Out-Null

$otras = New-Object 'System.Collections.Generic.List[string]'
$validas = New-Object 'System.Collections.Generic.List[string]'
$mensajes = 0
$vistos = 0
foreach ($l in [IO.File]::ReadAllLines($temporal, [Text.Encoding]::UTF8)) {
    if ($l -cmatch '\A\d+\.\d{9} \S+ ') {
        $validas.Add($l)
        if ($l -cmatch ('\A\d+\.\d{9} ' + [regex]::Escape($TopicTestigo) + ' ')) { $vistos += 1 } else { $mensajes += 1 }
    } else {
        $otras.Add($l)
    }
}
Remove-Item -LiteralPath $temporal
[IO.File]::WriteAllLines($ruta, $validas, (New-Object Text.UTF8Encoding($false)))

$problemas = New-Object 'System.Collections.Generic.List[string]'
if ($codigo -ne 27) { $problemas.Add("mosquitto_sub terminó con código $codigo, no por el tiempo pedido") }
if ($otras.Count -gt 0) {
    [IO.File]::WriteAllLines($rutaOtras, $otras, (New-Object Text.UTF8Encoding($false)))
    $problemas.Add("$($otras.Count) líneas sin la forma esperada")
}
if ($mensajes -eq 0) { $problemas.Add('ningún mensaje, sin contar los testigos') }
$completa = 'si'
if ($problemas.Count -gt 0) { $completa = 'no (' + ($problemas -join '; ') + ')' }
@(
    "proyecto: $Proyecto"
    "contenedor: $($c.Id)"
    "herramienta: mosquitto_sub dentro del contenedor de Mosquitto (entorno simulado, fuera del middleware), MQTT 5, QoS 1"
    "filtro: $Filtro"
    "topic del testigo: $TopicTestigo"
    "inicio: $inicio"
    "lista: $lista (se vio el testigo; lo anterior no está en la captura)"
    "fin: $fin"
    "duracion pedida: $DuracionSegundos s"
    "codigo de salida: $codigo"
    "salida de errores de mosquitto_sub: $errores"
    "mensajes: $mensajes"
    "testigos publicados: $testigos, capturados: $vistos"
    "lineas sin la forma esperada: $($otras.Count)"
    "completa: $completa"
) | Set-Content -LiteralPath $rutaInfo -Encoding UTF8
"Captura MQTT en $Carpeta, $mensajes mensajes, completa: $completa"
