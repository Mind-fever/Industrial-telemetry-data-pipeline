# Registra cada cierto intervalo el estado de los dos streams y de sus
# consumidores desde /jsz, con la hora de la estación (A4, 4.6 y 4.8). Es la
# observación externa a InfluxDB: sigue funcionando durante un corte de la base.
#
# Archivos: streams.csv (mensajes, bytes, capacidad y secuencias de cada
# stream) y consumidores.csv (pendientes, sin confirmar, reentregados y piso
# de confirmación de cada consumidor).
#
# Escribe los mismos archivos que medir-capacidad.ps1: en una corrida, uno u
# otro, nunca los dos sobre la misma carpeta.
#
#   .\scripts\observar-streams.ps1 -Carpeta $c -Proyecto ensayo-a10-p4 -DuracionSegundos 300
param(
    [Parameter(Mandatory)] [string]$Carpeta,
    [Parameter(Mandatory)] [string]$Proyecto,
    [Parameter(Mandatory)] [int]$DuracionSegundos,
    [int]$IntervaloSegundos = 10
)
. $PSScriptRoot\comun.ps1
Comprobar-Carpeta $Carpeta
Comprobar-Puertos $Proyecto 'nats'
$rutaS = Archivo $Carpeta 'streams.csv'
$rutaC = Archivo $Carpeta 'consumidores.csv'

$fin = (Get-Date).AddSeconds($DuracionSegundos)
do {
    Observar-Streams $rutaS $rutaC
    Start-Sleep -Seconds $IntervaloSegundos
} while ((Get-Date) -lt $fin)
Observar-Streams $rutaS $rutaC
"Observaciones guardadas en $rutaS y $rutaC"
