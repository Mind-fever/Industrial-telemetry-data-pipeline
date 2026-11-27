# Publica un payload conocido en el broker del entorno simulado, con QoS 1,
# como lo haría la fuente (A11). Sirve para seguir un dato desde el payload
# hasta el punto en InfluxDB y para los casos controlados.
#
# Antes de publicar, arma las identidades del payload con el mapeo del
# repositorio y comprueba en InfluxDB que ninguna tenga puntos: si una ya
# tiene, no publica, porque el punto viejo contaría como persistido (por
# ejemplo, repetir el ejemplo de A5 en el mismo proyecto). Un payload que el
# script no puede interpretar tampoco se publica: no se podría comprobar.
#
# El payload se guarda primero en un archivo de la corrida (UTF-8 sin BOM) y se
# publica desde ese archivo: así no pasa por las comillas de la línea de
# comandos ni por la codificación de la consola, y lo publicado queda como
# evidencia byte por byte.
#
# Archivos:
#   payload-<nombre>.json  el payload publicado (o el rechazado por puntos previos)
#   publicaciones.csv      una fila por publicación: hora, topic, archivo,
#                          bytes, SHA-256, identidades comprobadas sin puntos
#                          previos y, si es una repetición, de cuál (este
#                          script es su único escritor)
#
#   .\scripts\publicar-mqtt.ps1 -Carpeta $c -Proyecto ensayo-a11 -Nombre ejemplo-a5 `
#       -Topic planta/linea1/compresor-2 -Payload '{"ts":"2026-11-16T09:00:00.250-03:00","presion_bar":1.25,"en_marcha":true}'
param(
    [Parameter(Mandatory)] [string]$Carpeta,
    [Parameter(Mandatory)] [string]$Proyecto,
    [Parameter(Mandatory)] [ValidatePattern('^[a-z0-9-]+$')] [string]$Nombre,
    [Parameter(Mandatory)] [string]$Topic,
    [Parameter(Mandatory)] [string]$Payload,
    # Para el caso del payload repetido (una reentrega QoS 1): el nombre de una
    # publicación anterior de esta misma carpeta, con el mismo payload byte por
    # byte. Sus identidades ya tienen puntos (los de esa publicación), así que
    # no se comprueban puntos previos.
    [ValidatePattern('^[a-z0-9-]*$')] [string]$RepeticionDe = '',
    # Por defecto, config\mapeos del repositorio.
    [string]$Mapeos = '',
    [string]$FuenteMqtt = 'mqtt-01',
    [string]$CampoTimestamp = 'ts'
)
. $PSScriptRoot\comun.ps1
# En PowerShell 5.1, $PSScriptRoot está vacío en los valores por defecto de
# param: el valor se completa acá.
if (-not $Mapeos) { $Mapeos = Join-Path $PSScriptRoot '..\config\mapeos' }
Comprobar-Carpeta $Carpeta
Comprobar-Puertos $Proyecto 'influxdb'
$c = Contenedor $Proyecto 'mosquitto'
if (-not $c.State.Running) { throw "El servicio mosquitto del proyecto $Proyecto no está corriendo" }

$archivo = Archivo $Carpeta "payload-$Nombre.json"
[IO.File]::WriteAllText($archivo, $Payload, (New-Object Text.UTF8Encoding($false)))

$registro = Join-Path $Carpeta 'publicaciones.csv'
if ($RepeticionDe) {
    $original = Join-Path $Carpeta "payload-$RepeticionDe.json"
    $publicado = @()
    if (Test-Path -LiteralPath $registro) { $publicado = @(Import-Csv -LiteralPath $registro -Encoding UTF8 | Where-Object { $_.archivo -ceq "payload-$RepeticionDe.json" }) }
    if ($publicado.Count -ne 1) { throw "No se publica ${Nombre}: $RepeticionDe no es una publicación de esta carpeta" }
    if ([IO.File]::ReadAllText($original) -cne $Payload) { throw "No se publica ${Nombre}: el payload no es igual, byte por byte, al de $RepeticionDe" }
    $previos = [pscustomobject]@{ identidades = 0; previas = @() }
} else {
    $previos = Puntos-Previos-De-Payload (Leer-Mapeo $Mapeos) $FuenteMqtt $Topic $Payload $CampoTimestamp
    if ($previos.previas.Count -gt 0) {
        throw "No se publica ${Nombre}: $($previos.previas.Count) identidades ya tienen puntos en InfluxDB ($($previos.previas -join ', ')). Usar otro timestamp o un proyecto con la base vacía."
    }
}

$destino = "/tmp/payload-$Nombre.json"
Ejecutar-Nativo { docker cp $archivo "$($c.Id):$destino" } | Out-Null
Exigir-Exito 'docker cp del payload'

$hora = Hora
$salida = Ejecutar-Nativo { docker exec $c.Id mosquitto_pub -V 5 -q 1 -t $Topic -f $destino }
Exigir-Exito "mosquitto_pub ($($salida -join ' | '))"

[pscustomobject]@{
    hora = $hora; topic = $Topic; archivo = Split-Path -Leaf $archivo
    bytes = (Get-Item -LiteralPath $archivo).Length
    sha256 = (Get-FileHash -LiteralPath $archivo -Algorithm SHA256).Hash
    identidades_sin_puntos_previos = $previos.identidades; repeticion_de = $RepeticionDe
} | Export-Csv -LiteralPath $registro -Append -NoTypeInformation -Encoding UTF8
if ($RepeticionDe) { "Publicado $Nombre en $Topic a las $hora (repetición de $RepeticionDe)" }
else { "Publicado $Nombre en $Topic a las $hora ($($previos.identidades) identidades sin puntos previos)" }
