# Observa y guarda el cierre de una corrida (Observar-Cierre, comun.ps1), con
# el ensayo todavía levantado: simuladores detenidos, cada adaptador con
# pendientes en 0 en una muestra posterior y el piso de confirmación del
# consumidor persistencia en la última secuencia de TELEMETRIA (A12).
#
# Sirve cuando la decodificación de una captura quedó pendiente:
# porcentaje-persistido.ps1 no se puede correr hasta decodificar, y eso se hace
# con el ensayo detenido, cuando ya no hay NATS para observar el piso. Después,
# porcentaje-persistido.ps1 -CierreGuardado cierre-guardado.csv usa este
# cierre en lugar de observarlo.
#
# Archivos:
#   cierre-guardado.csv  cada paso observado (hora, paso, detalle)
#   cierre-guardado.txt  observado (hora), cierre (alcanzado o no alcanzado),
#                        objetivo (secuencia) y una línea "inconcluso:" por motivo
#
#   .\scripts\guardar-cierre.ps1 -Carpeta $c -Proyecto ensayo-a12
param(
    [Parameter(Mandatory)] [string]$Carpeta,
    [Parameter(Mandatory)] [string]$Proyecto,
    [int]$EsperaMaximaSegundos = 120
)
. $PSScriptRoot\comun.ps1
Comprobar-Carpeta $Carpeta
Comprobar-Puertos $Proyecto
$rutaCsv = Archivo $Carpeta 'cierre-guardado.csv'
$rutaTxt = Archivo $Carpeta 'cierre-guardado.txt'

$observado = Hora
$c = Observar-Cierre $Proyecto $EsperaMaximaSegundos
@($c.filas) | Export-Csv -LiteralPath $rutaCsv -NoTypeInformation -Encoding UTF8
@(
    "proyecto: $Proyecto"
    "observado: $observado"
    "cierre: $($c.cierre)"
    "objetivo: $($c.objetivo)"
) + @($c.inconcluso | ForEach-Object { "inconcluso: $_" }) | Set-Content -LiteralPath $rutaTxt -Encoding UTF8
"Cierre guardado en $Carpeta`: $($c.cierre), objetivo $($c.objetivo)"
