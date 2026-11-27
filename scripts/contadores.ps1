# Guarda la última muestra de contadores de cada componente (A4, 4.8; A10),
# leída de InfluxDB, al principio o al final de una corrida de A11. Sirven
# para explicar una diferencia del porcentaje persistido (lecturas leídas,
# rechazadas, descartadas, pendientes), no para calcularlo.
#
# Archivo: contadores-<momento>.csv, en formato largo (una fila por campo):
# hora de la muestra, componente, stream, campo y valor. Cada componente
# publica cada 10 s, así que la muestra puede tener hasta unos 10 s.
# Un componente sin muestra en el último minuto no aparece: eso es "sin
# observación", no un cero.
#
#   .\scripts\contadores.ps1 -Carpeta $c -Proyecto ensayo-a11 -Momento inicio
param(
    [Parameter(Mandatory)] [string]$Carpeta,
    [Parameter(Mandatory)] [string]$Proyecto,
    [Parameter(Mandatory)] [ValidateSet('inicio', 'fin')] [string]$Momento
)
. $PSScriptRoot\comun.ps1
Comprobar-Carpeta $Carpeta
Comprobar-Puertos $Proyecto 'influxdb'
$ruta = Archivo $Carpeta "contadores-$Momento.csv"

$consultada = Hora
$filas = New-Object 'System.Collections.Generic.List[object]'
foreach ($serie in @(Consultar-Influx 'SELECT * FROM contadores WHERE time > now() - 1m GROUP BY componente, stream ORDER BY time DESC LIMIT 1')) {
    if (-not $serie) { continue }
    $fila = $serie.values[0]
    for ($i = 1; $i -lt $serie.columns.Count; $i++) {
        if ($null -eq $fila[$i]) { continue }
        $filas.Add([pscustomobject]@{
            consultada = $consultada; hora_muestra = Hora-De-Ns ([int64]$fila[0])
            componente = $serie.tags.componente; stream = $serie.tags.stream
            campo = $serie.columns[$i]; valor = [string]$fila[$i]
        })
    }
}
if ($filas.Count -eq 0) { throw 'Sin observación: ningún componente publicó contadores en el último minuto' }
$filas | Export-Csv -LiteralPath $ruta -NoTypeInformation -Encoding UTF8
$componentes = @($filas | ForEach-Object { "$($_.componente) $($_.stream)".Trim() } | Sort-Object -Unique)
"Contadores ($Momento) en $ruta`: $($componentes -join ', ')"
