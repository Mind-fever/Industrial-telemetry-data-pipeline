# Guarda de InfluxDB lo que necesita analizar-regimen.ps1 de una corrida de
# A13, con el ensayo todavía levantado. Después el análisis corre solo con
# archivos: se puede repetir sin servicios y cada número tiene su respuesta
# cruda.
#
# La ventana de medición sale de linea-de-tiempo.csv ("Inicio de la
# medición" y "Fin de la medición", reloj de la estación). Se guardan:
#   - contadores y latencia desde 120 s antes del inicio hasta 60 s después
#     del fin: hace falta la muestra anterior al inicio para saber qué
#     período resume la primera muestra de la ventana (A10: cada muestra de
#     latencia resume lo confirmado desde la toma anterior);
#   - la cantidad de puntos de telemetria por fuente con timestamp dentro de
#     la ventana [inicio, fin), el contraste de las tasas.
#
# Los timestamps de las muestras y de los puntos son del reloj de Docker; la
# ventana, del de la estación. En A12 la diferencia entre los dos quedó entre
# -0,50 y +0,40 s alrededor del restablecimiento (README de A12).
#
# Archivos: influx-contadores.csv (una fila por muestra, con los campos como
# columnas), influx-latencia.csv, influx-telemetria-conteo.csv y las
# respuestas crudas comprimidas en influx-regimen/.
#
#   .\scripts\extraer-regimen.ps1 -Carpeta $c -Proyecto ensayo-a13-1
param(
    [Parameter(Mandatory)] [string]$Carpeta,
    [Parameter(Mandatory)] [string]$Proyecto,
    [int]$MargenAntesSegundos = 120,
    [int]$MargenDespuesSegundos = 60
)
. $PSScriptRoot\comun.ps1
Comprobar-Carpeta $Carpeta
Comprobar-Puertos $Proyecto 'influxdb'
$rutaCont = Archivo $Carpeta 'influx-contadores.csv'
$rutaLat = Archivo $Carpeta 'influx-latencia.csv'
$rutaTel = Archivo $Carpeta 'influx-telemetria-conteo.csv'
$crudas = Join-Path $Carpeta 'influx-regimen'
if (Test-Path -LiteralPath $crudas) { throw "La carpeta $crudas ya existe y no se sobrescribe" }
New-Item -ItemType Directory -Path $crudas | Out-Null

$linea = Join-Path $Carpeta 'linea-de-tiempo.csv'
$inicio = [int64](Fila-Unica $linea 'evento' 'Inicio de la medición').ns
$fin = [int64](Fila-Unica $linea 'evento' 'Fin de la medición').ns
if ($fin -le $inicio) { throw 'El fin de la medición no es posterior al inicio' }
$desde = $inicio - [int64]$MargenAntesSegundos * 1000000000
$hasta = $fin + [int64]$MargenDespuesSegundos * 1000000000

# Una fila por punto: hora_ns, las etiquetas pedidas y cada campo como
# columna (vacía si el punto no lo trae).
function Filas-De-Series($Series, [string[]]$Etiquetas) {
    $campos = New-Object System.Collections.Generic.List[string]
    foreach ($s in $Series) { foreach ($c in $s.columns) { if ($c -cne 'time' -and -not $campos.Contains($c)) { $campos.Add($c) } } }
    foreach ($s in $Series) {
        foreach ($v in $s.values) {
            $f = [ordered]@{ hora_ns = [string]$v[0]; hora = Hora-De-Ns ([int64]$v[0]) }
            foreach ($e in $Etiquetas) { $f[$e] = [string]$s.tags.$e }
            foreach ($c in $campos) {
                $i = [array]::IndexOf($s.columns, $c)
                $f[$c] = $(if ($i -ge 0 -and $null -ne $v[$i]) { [string]$v[$i] } else { '' })
            }
            [pscustomobject]$f
        }
    }
}

$r = Consultar-Influx-Guardando "SELECT * FROM contadores WHERE time >= $desde AND time <= $hasta GROUP BY componente, stream" (Join-Path $crudas 'contadores.json.gz')
$filas = @(Filas-De-Series $r.series @('componente', 'stream'))
if ($filas.Count -eq 0) { throw 'Sin observación: no hay muestras de contadores en la ventana' }
$filas | Export-Csv -LiteralPath $rutaCont -NoTypeInformation -Encoding UTF8

$r = Consultar-Influx-Guardando "SELECT * FROM latencia WHERE time >= $desde AND time <= $hasta GROUP BY fuente" (Join-Path $crudas 'latencia.json.gz')
$lat = @(Filas-De-Series $r.series @('fuente'))
if ($lat.Count -gt 0) { $lat | Export-Csv -LiteralPath $rutaLat -NoTypeInformation -Encoding UTF8 }
else { '"hora_ns","hora","fuente","eventos","excluidas","max_ns","media_ns","p50_ns","p95_ns"' | Set-Content -LiteralPath $rutaLat -Encoding UTF8 }

$r = Consultar-Influx-Guardando "SELECT count(valor) FROM telemetria WHERE time >= $inicio AND time < $fin GROUP BY fuente" (Join-Path $crudas 'telemetria-conteo.json.gz')
$conteo = @(foreach ($s in $r.series) {
        [pscustomobject]@{ fuente = $s.tags.fuente; desde_ns = [string]$inicio; hasta_ns = [string]$fin; puntos = [string]$s.values[0][1] }
    })
if ($conteo.Count -gt 0) { $conteo | Export-Csv -LiteralPath $rutaTel -NoTypeInformation -Encoding UTF8 }
else { '"fuente","desde_ns","hasta_ns","puntos"' | Set-Content -LiteralPath $rutaTel -Encoding UTF8 }

"Extraído en $Carpeta`: $($filas.Count) muestras de contadores, $($lat.Count) de latencia, puntos de telemetría de $($conteo.Count) fuentes"
