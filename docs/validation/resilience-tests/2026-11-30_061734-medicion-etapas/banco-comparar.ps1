# Banco de Comparar-Identidades: la versión del repositorio contra una
# variante sin New-Object ni llamadas a funciones por identidad. Mismos datos
# sintéticos (240.000 identidades, un punto cada una) y comparación de las
# filas de salida campo por campo.
param([string]$Repo = 'C:\Repos\Industrial-telemetry-data-pipeline', [int]$N = 240000)
. (Join-Path $Repo 'scripts\comun.ps1')

function Comparar-Variante($Esperado, $Puntos, [double]$Tolerancia, $InicioNs = $null) {
    foreach ($e in $Esperado.identidades.Values) {
        $estado = 'falta'
        $encontrado = ''
        $unidades = ''
        if ($Puntos.ContainsKey($e.clave)) {
            $lista = $Puntos[$e.clave]
            $mismaUnidad = 0
            $dentro = 0
            $limite = $Tolerancia * [Math]::Max(1.0, [Math]::Abs($e.valor_esperado))
            $k = 0
            foreach ($pt in $lista) {
                if ($k -gt 0) { $unidades += ' '; $encontrado += ' ' }
                $k += 1
                $unidades += $pt.unidad
                $encontrado += ([double]$pt.valor).ToString('R', $Invariante)
                if ($pt.unidad -ceq $e.unidad) {
                    $mismaUnidad += 1
                    if ([Math]::Abs($pt.valor - $e.valor_esperado) -le $limite) { $dentro += 1 }
                }
            }
            if ($mismaUnidad -eq 0) { $estado = 'unidad distinta' }
            elseif ($dentro -gt 0) { $estado = 'correcta' }
            else { $estado = 'valor distinto' }
        }
        if ($null -ne $InicioNs -and $e.timestamp -lt $InicioNs -and $e.procedencia -cne 'publicación comprobada') { $estado = 'anterior al inicio' }
        if ($Esperado.conflictos.Contains($e.clave)) { $estado = 'conflicto' }
        $resto = [int64]0
        $ms = [Math]::DivRem([int64]$e.timestamp, [int64]1000000, [ref]$resto)
        if ($resto -lt 0) { $ms -= 1 }
        [pscustomobject]@{
            fuente = $e.fuente; activo = $e.activo; variable = $e.variable; unidad = $e.unidad
            timestamp = [string]$e.timestamp; hora = [DateTimeOffset]::FromUnixTimeMilliseconds($ms).ToLocalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffzzz')
            valor_esperado = ([double]$e.valor_esperado).ToString('R', $Invariante); unidad_encontrada = $unidades; valor_encontrado = $encontrado
            estado = $estado; procedencia = $e.procedencia; origen = $e.origen
        }
    }
}

$esperado = Nuevo-Esperado
$puntos = Nuevo-Diccionario
$base = [int64]1795700000000000000
for ($i = 0; $i -lt $N; $i++) {
    $ts = $base + [int64]$i * 16666667
    $clave = "modbus-01|equipo-$($i % 10 + 1)|temperatura|$ts"
    $v = ($i % 50) * 0.1
    $esperado.identidades[$clave] = [pscustomobject]@{ clave = $clave; fuente = 'modbus-01'; activo = "equipo-$($i % 10 + 1)"; variable = 'temperatura'; unidad = '°C'
        timestamp = $ts; valor_esperado = $v; origen = 'holding:0'; valor_lectura = $i % 50; procedencia = 'entrada del núcleo' }
    if ($i % 1000 -ne 7) {
        $l = New-Object 'System.Collections.Generic.List[object]'
        $l.Add([pscustomobject]@{ unidad = $(if ($i % 1000 -eq 3) { 'K' } else { '°C' }); valor = $(if ($i % 1000 -eq 5) { $v + 1 } else { $v }) })
        if ($i % 1000 -eq 9) { $l.Add([pscustomobject]@{ unidad = 'K'; valor = 2.5 }) }
        $puntos[$clave] = $l
    }
}
[void]$esperado.conflictos.Add("modbus-01|equipo-1|temperatura|$base")
"datos listos: $N identidades"
$s = [Diagnostics.Stopwatch]::StartNew(); $a = @(Comparar-Identidades $esperado $puntos 1e-9 ($base + 5)); $s.Stop(); "repositorio: $([Math]::Round($s.Elapsed.TotalSeconds,1)) s"
$s = [Diagnostics.Stopwatch]::StartNew(); $b = @(Comparar-Variante $esperado $puntos 1e-9 ($base + 5)); $s.Stop(); "variante:    $([Math]::Round($s.Elapsed.TotalSeconds,1)) s"
$dif = 0
for ($i = 0; $i -lt $a.Count; $i++) {
    foreach ($p in $a[$i].PSObject.Properties) { if ("$($p.Value)" -cne "$($b[$i].$($p.Name))") { $dif += 1; if ($dif -le 5) { "diferencia fila $i $($p.Name): '$($p.Value)' / '$($b[$i].$($p.Name))'" } } }
}
"filas $($a.Count) / $($b.Count), campos distintos: $dif"
$estados = @{}; foreach ($r in $a) { $estados[$r.estado] = 1 + $estados[$r.estado] }; ($estados.GetEnumerator() | % { "$($_.Key)=$($_.Value)" }) -join ', '
