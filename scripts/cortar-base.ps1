# Corta InfluxDB en un ensayo de A12 y registra la orden, el retorno del
# comando y el estado observado del contenedor. Los ensayos se limitan a
# "fallas lógicas y cortes temporales del servicio de base de datos"
# (anteproyecto, VIII.A):
#   detener: docker compose stop. El servicio deja de estar: corte temporal.
#   pausar:  docker compose pause. InfluxDB sigue desplegado, pero su proceso
#            queda suspendido. Es una interpretación experimental propia de
#            "fallas lógicas". Qué hace el middleware ante eso (un timeout,
#            una reentrega, una escritura que se completa al reanudar) es lo
#            que el ensayo tiene que distinguir: acá no se supone nada.
#
# Lo restablece hitos-corte.ps1 con el mismo -Modo.
#
# Archivos: corte.csv (una fila por paso, con la hora de la estación y en
# nanosegundos Unix) y corte.txt (el resumen). Si el comando falla o el
# contenedor no queda en el estado esperado, el script termina con código 1:
# ese intento de corte no sirve.
#
#   .\scripts\cortar-base.ps1 -Carpeta $c -Proyecto ensayo-a12 -Modo detener
param(
    [Parameter(Mandatory)] [string]$Carpeta,
    [Parameter(Mandatory)] [string]$Proyecto,
    [Parameter(Mandatory)] [ValidateSet('detener', 'pausar')] [string]$Modo,
    [int]$PlazoComposeSegundos = 120
)
. $PSScriptRoot\comun.ps1
Comprobar-Carpeta $Carpeta
Comprobar-Puertos $Proyecto
$rutaCsv = Archivo $Carpeta 'corte.csv'
$rutaTxt = Archivo $Carpeta 'corte.txt'

$verbo = @{ 'detener' = 'stop'; 'pausar' = 'pause' }[$Modo]
$filas = New-Object System.Collections.Generic.List[object]
function Paso([string]$Instante, [string]$Que, [string]$Detalle) {
    $filas.Add([pscustomobject]@{ instante = $Instante; instante_ns = [string](Ns-De-Hora $Instante); paso = $Que; detalle = $Detalle })
}
function Escribir([string]$Resultado) {
    $filas | Export-Csv -LiteralPath $rutaCsv -NoTypeInformation -Encoding UTF8
    $txt = @("modo: $Modo (docker compose $verbo influxdb)", "proyecto: $Proyecto") +
        @($filas | ForEach-Object { "$($_.instante)  $($_.paso): $($_.detalle)" }) + @("resultado: $Resultado")
    $txt | Set-Content -LiteralPath $rutaTxt -Encoding UTF8
    $txt
}

$c = Contenedor $Proyecto 'influxdb'
if (-not $c.State.Running -or $c.State.Paused) { throw "InfluxDB tiene que estar corriendo y sin pausa antes del corte (Status=$($c.State.Status))" }
Paso (Hora) 'Estado antes del corte' "Status=$($c.State.Status); arranque del contenedor $(Hora-De-Ns (Ns-De-Docker $c.State.StartedAt)) (State.StartedAt $($c.State.StartedAt))"

$orden = Hora
# Con plazo: un docker compose colgado no deja el script esperando sin fin.
$r = Nativo-Con-Plazo 'docker' @('compose', '-p', $Proyecto, $verbo, 'influxdb') $PlazoComposeSegundos
$codigo = $r.codigo
$retorno = Hora
Paso $orden 'Orden del corte' "docker compose $verbo influxdb"
if ($r.vencido) {
    Paso $retorno 'Retorno del comando' "no terminó en $PlazoComposeSegundos s y se detuvo"
    Escribir "el comando no terminó en $PlazoComposeSegundos s: este intento de corte no sirve"
    exit 1
}
Paso $retorno 'Retorno del comando' "código $codigo; salida: $($r.salida -join ' | ')"
if ($codigo -ne 0) {
    Escribir "el comando falló (código $codigo): este intento de corte no sirve"
    exit 1
}

$d = Contenedor $Proyecto 'influxdb'
$esperado = if ($Modo -eq 'detener') { -not $d.State.Running } else { $d.State.Paused -and $d.State.Running }
$detalle = "Status=$($d.State.Status), Running=$($d.State.Running), Paused=$($d.State.Paused)"
if ($Modo -eq 'detener') { $detalle += ", FinishedAt $($d.State.FinishedAt), código de salida $($d.State.ExitCode)" }
Paso (Hora) 'Estado observado' $detalle
if (-not $esperado) {
    Escribir "InfluxDB no quedó en el estado esperado ($detalle): este intento de corte no sirve"
    exit 1
}
Escribir 'corte en curso'
