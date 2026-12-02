# Decodifica una captura de red cuya decodificación quedó pendiente al
# terminar capturar-red.ps1 (por ejemplo, porque Docker detuvo a tshark por
# falta de memoria). Se corre con el ensayo detenido, sobre el pcap guardado,
# en la misma carpeta de la corrida (A12).
#
# Exige que captura-<servicio>.txt diga "decodificacion: pendiente". No
# cambia ese archivo: escribe aparte lo que capturar-red habría escrito.
#
# Archivos:
#   lecturas-nucleo.csv o registros-modbus.csv, y problemas-<servicio>.csv y
#                               (Modbus) copias-tcp-<servicio>.csv si
#                               hay, iguales a los de capturar-red
#   decodificacion-<servicio>.txt memoria libre antes de decodificar, tshark y
#                               su límite, resumen y "completa: si" o "completa:
#                               no (motivo)", que suma los problemas de la
#                               captura y los de la decodificación.
#                               porcentaje-persistido y analizar-corte toman
#                               este estado (Estado-Captura, en comun.ps1)
#
# Si tshark vuelve a fallar, el script termina con código 1 y no escribe
# nada: se puede repetir con otro -LimiteTshark.
#
#   .\scripts\decodificar-captura.ps1 -Carpeta $c -Servicio nucleo
param(
    [Parameter(Mandatory)] [string]$Carpeta,
    [Parameter(Mandatory)] [ValidateSet('nucleo', 'simulador-modbus', 'adaptador-modbus')] [string]$Servicio,
    [ValidatePattern('\A\d+[mg]\z')] [string]$LimiteTshark = '1g'
)
. $PSScriptRoot\comun.ps1
Comprobar-Carpeta $Carpeta

$info = Join-Path $Carpeta "captura-$Servicio.txt"
if (-not (Test-Path -LiteralPath $info)) { throw "Falta captura-$Servicio.txt en $Carpeta" }
$lineas = @(Get-Content -LiteralPath $info -Encoding UTF8)
function Valor([string]$Clave) {
    $l = @($lineas | Where-Object { $_.StartsWith("${Clave}: ") })
    if ($l.Count -ne 1) { throw "captura-$Servicio.txt no tiene una línea '${Clave}:'" }
    $l[0].Substring($Clave.Length + 2)
}
if (-not (Valor 'decodificacion').StartsWith('pendiente')) { throw "La decodificación de captura-$Servicio.txt no está pendiente: $(Valor 'decodificacion')" }
$problemasCaptura = Valor 'problemas de la captura'
$rutaPcap = Join-Path $Carpeta (Valor 'pcap')
if (-not (Test-Path -LiteralPath $rutaPcap)) { throw "Falta el pcap $rutaPcap" }
$rutaInfo = Archivo $Carpeta "decodificacion-$Servicio.txt"

$memoria = Memoria-Libre
$inicio = Hora
$d = Decodificar-Pcap $Carpeta $Servicio $rutaPcap
$problemas = New-Object 'System.Collections.Generic.List[string]'
if ($problemasCaptura -cne 'ninguno') { $problemas.Add("problemas de la captura: $problemasCaptura") }
foreach ($p in $d.problemas) { $problemas.Add($p) }
$completa = 'si'
if ($problemas.Count -gt 0) { $completa = 'no (' + ($problemas -join '; ') + ')' }
@(
    "servicio: $Servicio"
    "pcap: $(Split-Path -Leaf $rutaPcap)"
    "decodificacion: posterior a la captura, con decodificar-captura.ps1"
    "memoria libre antes de decodificar: $memoria ($inicio)"
    "inicio: $inicio"
    "fin: $(Hora)"
    $d.resumen
    "completa: $completa"
) | Set-Content -LiteralPath $rutaInfo -Encoding UTF8
"Decodificación de captura-$Servicio en $Carpeta, completa: $completa"
