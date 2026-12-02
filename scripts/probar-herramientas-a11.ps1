# Pruebas de las herramientas de A11, antes de usarlas en un ensayo. No
# levanta el middleware ni un proyecto de ensayo: la parte "funciones" corre
# sin contenedores, y la parte "contenedores" usa contenedores descartables
# del proyecto prueba-a11-herramientas (un servidor HTTP y uno Modbus de
# juguete hechos con nc, un Mosquitto, un NATS y un InfluxDB vacíos, y
# contenedores quietos con nombre de simulador y de adaptador) y pcaps
# sintéticos que decodifica tshark, con datos inventados para cada caso. Al
# terminar borra los contenedores.
#
# Escribe resultados.txt en la carpeta, una línea PASA o FALLA por caso, y
# termina con código 1 si alguno falla. La parte "contenedores" necesita los
# puertos 8086 y 8222 libres (entorno principal y ensayos bajados).
#
#   $c = .\scripts\nueva-corrida.ps1 -Base docs\validation\functional-tests -Escenario prueba-herramientas
#   .\scripts\probar-herramientas-a11.ps1 -Carpeta $c
param(
    [Parameter(Mandatory)] [string]$Carpeta,
    [ValidateSet('todo', 'funciones', 'contenedores')] [string]$Parte = 'todo'
)
. $PSScriptRoot\comun.ps1
Comprobar-Carpeta $Carpeta
$rutaResultados = Archivo $Carpeta 'resultados.txt'
$resultados = New-Object 'System.Collections.Generic.List[string]'

function Prueba([string]$Nombre, [scriptblock]$Cuerpo) {
    try { & $Cuerpo; $resultados.Add("PASA  $Nombre") }
    catch { $resultados.Add("FALLA $Nombre ($($_.Exception.Message))") }
}
function Igual($Obtenido, $Esperado, [string]$Que) {
    if ("$Obtenido" -cne "$Esperado") { throw "${Que}: se obtuvo '$Obtenido', se esperaba '$Esperado'" }
}
function Empieza($Obtenido, [string]$Esperado, [string]$Que) {
    if (-not "$Obtenido".StartsWith($Esperado, [StringComparison]::Ordinal)) { throw "${Que}: se obtuvo '$Obtenido', se esperaba que empezara con '$Esperado'" }
}
function Falla-Con([scriptblock]$Cuerpo, [string]$Fragmento) {
    $fallo = $null
    try { [void](& $Cuerpo) } catch { $fallo = $_.Exception.Message }
    if ($null -eq $fallo) { throw "no falló (se esperaba: $Fragmento)" }
    if ($fallo -notlike "*$Fragmento*") { throw "falló por otro motivo: $fallo" }
}
function Linea([string]$Ruta, [string]$Prefijo) {
    $l = @(Get-Content -LiteralPath $Ruta -Encoding UTF8 | Where-Object { $_.StartsWith($Prefijo) })
    if ($l.Count -ne 1) { throw "$Ruta no tiene una línea '$Prefijo'" }
    $l[0]
}
function Escribir([string]$Ruta, [string]$Texto) {
    [IO.File]::WriteAllText($Ruta, $Texto.Replace("`r`n", "`n"), (New-Object Text.UTF8Encoding($false)))
}
# Corre otro script de esta carpeta en un PowerShell aparte, como se usa en un
# ensayo, y devuelve su salida. $LASTEXITCODE queda con su código. Solo para
# argumentos sin comillas: pasar un JSON a otro powershell.exe por la línea
# de comandos le quita las comillas.
function Correr([string]$Script, [string[]]$Argumentos) {
    Ejecutar-Nativo { powershell.exe -NoProfile -File (Join-Path $PSScriptRoot $Script) @Argumentos }
}
function Subcarpeta([string]$Nombre) {
    $r = Join-Path $Carpeta $Nombre
    if (Test-Path -LiteralPath $r) { throw "$r ya existe" }
    (New-Item -ItemType Directory -Path $r).FullName
}
# Timestamp RFC 3339 en -03:00 con nueve decimales, como lo escribiría una
# fuente, a partir de nanosegundos Unix.
function Rfc3339-De-Ns([int64]$Ns) {
    $resto = [int64]0
    $s = [Math]::DivRem($Ns, [int64]1000000000, [ref]$resto)
    [DateTimeOffset]::FromUnixTimeSeconds($s).ToOffset([TimeSpan]::FromHours(-3)).ToString('yyyy-MM-ddTHH:mm:ss', $Invariante) + '.' + $resto.ToString('D9') + '-03:00'
}

# ---------------------------------------------------------------------------
if ($Parte -ne 'contenedores') {
    $temporal = Join-Path ([IO.Path]::GetTempPath()) ("probar-a11-" + [Guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $temporal | Out-Null

    Prueba 'Leer-Mapeo lee los mapeos desplegados: 30 entradas por fuente y escalas exactas' {
        $m = Leer-Mapeo (Join-Path $PSScriptRoot '..\config\mapeos')
        Igual (@($m.Keys | Sort-Object) -join ',') 'modbus-01,mqtt-01' 'fuentes'
        Igual $m['modbus-01'].Count 30 'entradas de modbus-01'
        Igual $m['mqtt-01'].Count 30 'entradas de mqtt-01'
        $v = $m['modbus-01']['holding:1']
        Igual "$($v.activo) $($v.variable) $($v.unidad) $(Texto-Real $v.factor)" 'equipo-1 velocidad rad/s 0.10471975511965978' 'holding:1'
        $t = $m['mqtt-01']['planta/linea1/compresor-2:temperatura_c']
        Igual ([BitConverter]::ToString([Text.Encoding]::UTF8.GetBytes($t.unidad))) 'C2-B0-43' 'bytes de °C'
        Igual "$($m['mqtt-01']['planta/linea1/compresor-2:presion_bar'].unidad) $(Texto-Real $m['mqtt-01']['planta/linea1/compresor-2:presion_bar'].factor)" 'kPa 100' 'presion'
        Igual $m['mqtt-01']['planta/linea1/compresor-2:en_marcha'].unidad '1' 'unidad de en_marcha'
    }

    # Cada caso es un archivo con una sola cosa mal. Leer-Mapeo tiene que
    # cortar con un mensaje que diga qué y dónde.
    $base = "fuente: f-1`nentradas:`n"
    $buena = '  - {origen: "holding:0", activo: equipo-1, variable: temperatura, unidad: "°C", factor: 0.1, desplazamiento: 0}' + "`n"
    $malos = [ordered]@{
        'línea desconocida'              = @(($base + $buena + "otra: cosa`n"), 'línea 4: formato no esperado')
        'comentario al final de entrada' = @(($base + $buena.TrimEnd("`n") + " # nota`n"), 'línea 3: formato no esperado')
        'origen sin comillas'            = @(($base + '  - {origen: holding:0, activo: equipo-1, variable: temperatura, unidad: "°C", factor: 0.1, desplazamiento: 0}' + "`n"), 'línea 3: formato no esperado')
        'comillas simples'               = @(($base + "  - {origen: 'holding:0', activo: equipo-1, variable: temperatura, unidad: `"°C`", factor: 0.1, desplazamiento: 0}`n"), 'línea 3: formato no esperado')
        'secuencia de escape'            = @(($base + '  - {origen: "holding:0", activo: equipo-1, variable: temperatura, unidad: "' + [char]92 + 'u00b0C", factor: 0.1, desplazamiento: 0}' + "`n"), 'línea 3: formato no esperado')
        'campos en otro orden'           = @(($base + '  - {activo: equipo-1, origen: "holding:0", variable: temperatura, unidad: "°C", factor: 0.1, desplazamiento: 0}' + "`n"), 'línea 3: formato no esperado')
        'falta desplazamiento'           = @(($base + '  - {origen: "holding:0", activo: equipo-1, variable: temperatura, unidad: "°C", factor: 0.1}' + "`n"), 'línea 3: formato no esperado')
        'factor hexadecimal'             = @(($base + '  - {origen: "holding:0", activo: equipo-1, variable: temperatura, unidad: "°C", factor: 0x10, desplazamiento: 0}' + "`n"), "'0x10' no es un número finito")
        'factor infinito'                = @(($base + '  - {origen: "holding:0", activo: equipo-1, variable: temperatura, unidad: "°C", factor: 1e999, desplazamiento: 0}' + "`n"), "'1e999' no es un número finito")
        'factor con cero inicial'        = @(($base + '  - {origen: "holding:0", activo: equipo-1, variable: temperatura, unidad: "°C", factor: 010, desplazamiento: 0}' + "`n"), "factor: '010' tiene un cero inicial")
        'desplazamiento con cero inicial' = @(($base + '  - {origen: "holding:0", activo: equipo-1, variable: temperatura, unidad: "°C", factor: 1, desplazamiento: -01.5}' + "`n"), "desplazamiento: '-01.5' tiene un cero inicial")
        'origen repetido'                = @(($base + $buena + $buena), 'el origen holding:0 aparece dos veces')
        'fuente repetida en el archivo'  = @(($base + "fuente: f-2`n" + $buena), 'la fuente aparece dos veces')
        'fuente con mayúscula'           = @(("fuente: F-1`nentradas:`n" + $buena), 'línea 1: formato no esperado')
        'entrada antes de entradas'      = @(("fuente: f-1`n" + $buena + "entradas:`n"), "entrada antes de 'entradas:'")
        'sin fuente'                     = @(("entradas:`n" + $buena), "'entradas:' antes de la fuente")
        'sin entradas'                   = @("fuente: f-1`nentradas:`n", 'no tiene entradas')
        'sangría con tabulación'         = @(($base + "`t- {origen: `"holding:0`", activo: equipo-1, variable: temperatura, unidad: `"°C`", factor: 0.1, desplazamiento: 0}`n"), 'línea 3: formato no esperado')
        'guion sin espacio'              = @(($base + '  -{origen: "holding:0", activo: equipo-1, variable: temperatura, unidad: "°C", factor: 0.1, desplazamiento: 0}' + "`n"), 'línea 3: formato no esperado')
        'dos entradas en una línea'      = @(($base + $buena.TrimEnd("`n") + ', {origen: "holding:1"}' + "`n"), 'línea 3: formato no esperado')
    }
    $i = 0
    foreach ($caso in $malos.Keys) {
        $i += 1
        $dir = Join-Path $temporal "mapeo-$i"
        New-Item -ItemType Directory -Path $dir | Out-Null
        Escribir (Join-Path $dir 'f-1.yaml') $malos[$caso][0]
        $fragmento = $malos[$caso][1]
        Prueba "Leer-Mapeo corta con $caso" { Falla-Con { Leer-Mapeo $dir } $fragmento }
    }
    $dir = Join-Path $temporal 'mapeo-ceros-validos'
    New-Item -ItemType Directory -Path $dir | Out-Null
    Escribir (Join-Path $dir 'f-1.yaml') ($base + '  - {origen: "holding:0", activo: equipo-1, variable: temperatura, unidad: "°C", factor: 0.5, desplazamiento: 0}' + "`n")
    Prueba 'Leer-Mapeo admite 0 y 0.5 (el cero inicial solo se rechaza seguido de otra cifra)' {
        $e = (Leer-Mapeo $dir)['f-1']['holding:0']
        Igual "$(Texto-Real $e.factor) $(Texto-Real $e.desplazamiento)" '0.5 0' 'escala'
    }
    $dir = Join-Path $temporal 'mapeo-dos-archivos'
    New-Item -ItemType Directory -Path $dir | Out-Null
    Escribir (Join-Path $dir 'a.yaml') ($base + $buena)
    Escribir (Join-Path $dir 'b.yaml') ($base + $buena)
    Prueba 'Leer-Mapeo corta con la misma fuente en dos archivos' { Falla-Con { Leer-Mapeo $dir } 'la fuente f-1 ya está en otro archivo' }
    $dir = Join-Path $temporal 'mapeo-vacio'
    New-Item -ItemType Directory -Path $dir | Out-Null
    Prueba 'Leer-Mapeo corta sin archivos' { Falla-Con { Leer-Mapeo $dir } 'No hay archivos de mapeo' }

    # Valores de referencia calculados con Go, con la misma forma y la misma
    # conversión que el adaptador MQTT (rfc3339-go.go.txt y rfc3339-go.txt en
    # esta carpeta). Pares (texto, resultado): un hashtable no sirve, porque no
    # distingue la t minúscula de la T.
    $referencia = @(
        @('2026-11-16T09:00:00.250-03:00', '1794830400250000000'),
        @('2026-11-16T12:00:00Z', '1794830400000000000'),
        @('2026-11-16T12:00:00.000000001Z', '1794830400000000001'),
        @('2026-11-16T12:00:00.123456789+23:59', '1794744060123456789'),
        @('2026-11-16T12:00:00.5-23:59', '1794916740500000000'),
        @('1970-01-01T00:00:00Z', '0'),
        @('1969-12-31T23:59:59.999999999Z', '-1'),
        @('2262-04-11T23:47:16.854775807Z', '9223372036854775807'),
        @('2262-04-11T23:47:16.854775808Z', 'invalido'),
        @('1677-09-21T00:12:43.145224192Z', '-9223372036854775808'),
        @('1677-09-21T00:12:43.145224191Z', 'invalido'),
        @('2026-11-16T12:00:00,250Z', 'invalido'),
        @('2026-11-16T12:00:00.1234567890Z', 'invalido'),
        @('2026-11-16T12:00:00+24:00', 'invalido'),
        @('2026-11-16T12:00:00', 'invalido'),
        @('2026-02-30T12:00:00Z', 'invalido'),
        @('2026-11-16t12:00:00Z', 'invalido'),
        @('2026-11-16T24:00:00Z', 'invalido'),
        @("2026-11-16T12:00:00Z`n", 'invalido')
    )
    foreach ($par in $referencia) {
        $nombre = $par[0].Replace("`n", '\n')
        Prueba "Rfc3339-A-Ns de $nombre da lo mismo que Go ($($par[1]))" {
            $n = Rfc3339-A-Ns $par[0]
            $texto = 'invalido'
            if ($null -ne $n) { $texto = [string]$n }
            Igual $texto $par[1] $nombre
        }
    }

    Prueba 'Lecturas-De-Payload con el payload del simulador: tres lecturas, booleano falso como 0 y decimales exactos' {
        $p = Lecturas-De-Payload 'planta/linea1/compresor-3' '{"ts":"2026-11-26T03:10:00.123-03:00","presion_bar":6.35,"temperatura_c":41.07,"en_marcha":false}' 'ts'
        Igual "$($p.interpretado) $($p.lecturas.Count) $($p.rechazos)" 'True 3 0' 'resultado'
        $l = @($p.lecturas | Sort-Object origen | ForEach-Object { "$($_.origen)=$(Texto-Real $_.valor)@$($_.timestamp)" }) -join ' '
        Igual $l 'planta/linea1/compresor-3:en_marcha=0@1795673400123000000 planta/linea1/compresor-3:presion_bar=6.35@1795673400123000000 planta/linea1/compresor-3:temperatura_c=41.07@1795673400123000000' 'lecturas'
    }
    Prueba 'Lecturas-De-Payload con el ejemplo de A5' {
        $p = Lecturas-De-Payload 'planta/linea1/compresor-2' '{"ts":"2026-11-16T09:00:00.250-03:00","presion_bar":1.25,"en_marcha":true}' 'ts'
        $l = @($p.lecturas | Sort-Object origen | ForEach-Object { "$($_.origen)=$(Texto-Real $_.valor)@$($_.timestamp)" }) -join ' '
        Igual $l 'planta/linea1/compresor-2:en_marcha=1@1794830400250000000 planta/linea1/compresor-2:presion_bar=1.25@1794830400250000000' 'lecturas'
    }
    Prueba 'Lecturas-De-Payload con timestamp inválido: ninguna lectura y un rechazo por campo (interpretado)' {
        $p = Lecturas-De-Payload 't' '{"ts":"2026-11-16 09:00:00","presion_bar":1.25,"en_marcha":true}' 'ts'
        Igual "$($p.interpretado) $($p.lecturas.Count) $($p.rechazos) $($p.motivo)" 'True 0 2 timestamp ausente o inválido' 'resultado'
    }
    Prueba 'Lecturas-De-Payload con salto de línea al final del timestamp: inválido, como en Go' {
        $p = Lecturas-De-Payload 't' '{"ts":"2026-11-16T12:00:00Z\n","presion_bar":1.25}' 'ts'
        Igual "$($p.lecturas.Count) $($p.rechazos)" '0 1' 'resultado'
    }
    Prueba 'Lecturas-De-Payload sin timestamp o con TS en mayúsculas: ninguna lectura' {
        $p = Lecturas-De-Payload 't' '{"TS":"2026-11-16T09:00:00Z","presion_bar":1.25}' 'ts'
        Igual "$($p.lecturas.Count) $($p.rechazos)" '0 2' 'resultado'
    }
    Prueba 'Lecturas-De-Payload con timestamp numérico: el formato es RFC 3339, se rechaza' {
        $p = Lecturas-De-Payload 't' '{"ts":1794830400,"presion_bar":1.25}' 'ts'
        Igual "$($p.lecturas.Count) $($p.rechazos)" '0 1' 'resultado'
    }
    Prueba 'Lecturas-De-Payload con un campo de texto, uno nulo y un número entero' {
        $p = Lecturas-De-Payload 't' '{"ts":"2026-11-16T12:00:00Z","estado":"ok","nada":null,"ciclos":12}' 'ts'
        Igual "$($p.lecturas.Count) $($p.rechazos) $($p.lecturas[0].origen)=$(Texto-Real $p.lecturas[0].valor)" '1 2 t:ciclos=12' 'resultado'
    }
    Prueba 'Lecturas-De-Payload con un arreglo: no es un objeto, ninguna lectura (interpretado)' {
        $p = Lecturas-De-Payload 't' '[1,2]' 'ts'
        Igual "$($p.interpretado) $($p.motivo)" 'True no es un objeto' 'arreglo'
    }
    Prueba 'Lecturas-De-Payload con claves que solo difieren en mayúsculas: no interpretado (Go las acepta, ConvertFrom-Json no)' {
        $p = Lecturas-De-Payload 't' '{"ts":"2026-11-16T12:00:00Z","presion_bar":1.25,"Presion_bar":2}' 'ts'
        Igual "$($p.interpretado) $($p.lecturas.Count)" 'False 0' 'resultado'
        Empieza $p.motivo 'el script no pudo leer el JSON' 'motivo'
    }
    Prueba 'Lecturas-De-Payload con JSON ilegible: no interpretado' {
        Igual (Lecturas-De-Payload 't' '{"ts":' 'ts').interpretado 'False' 'ilegible'
    }
    Prueba 'Lecturas-De-Payload sin poder leer el texto de un número: no interpretado, sin lecturas a medias' {
        $p = Lecturas-De-Payload 't' '{"ts":"2026-11-16T12:00:00Z","a":1,"b":{"a":2}}' 'ts'
        Igual "$($p.interpretado) $($p.lecturas.Count) $($p.motivo)" "False 0 no se pudo leer el texto del número de 'a'" 'resultado'
    }

    # Conjunto esperado y comparación, con puntos inventados.
    $mapeoPrueba = Leer-Mapeo (Join-Path $PSScriptRoot '..\config\mapeos')
    Prueba 'Agregar-Lectura y Comparar-Identidades: cada estado, repetidas, conflicto en el denominador y no válidas' {
        $e = Nuevo-Esperado
        $t = [int64]1794830400000000000
        Agregar-Lectura $e $mapeoPrueba 'modbus-01' 'holding:0' 235 $t 'prueba'    # correcta
        Agregar-Lectura $e $mapeoPrueba 'modbus-01' 'holding:0' 235 $t 'prueba'    # repetida
        Agregar-Lectura $e $mapeoPrueba 'modbus-01' 'holding:1' 1200 $t 'prueba'   # correcta, factor 2π/60
        Agregar-Lectura $e $mapeoPrueba 'modbus-01' 'holding:2' 100 $t 'prueba'    # falta
        Agregar-Lectura $e $mapeoPrueba 'modbus-01' 'holding:4' 300 $t 'prueba'    # unidad distinta
        Agregar-Lectura $e $mapeoPrueba 'modbus-01' 'holding:8' 400 $t 'prueba'    # valor distinto
        Agregar-Lectura $e $mapeoPrueba 'modbus-01' 'holding:12' 500 $t 'prueba'   # correcta dentro de la tolerancia
        Agregar-Lectura $e $mapeoPrueba 'modbus-01' 'holding:16' 600 $t 'prueba'   # conflicto, aunque haya un punto
        Agregar-Lectura $e $mapeoPrueba 'modbus-01' 'holding:16' 601 $t 'prueba'
        Agregar-Lectura $e $mapeoPrueba 'modbus-01' 'holding:3' 7 $t 'prueba'      # sin entrada
        Agregar-Lectura $e $mapeoPrueba 'opcua-01' 'x' 1 $t 'prueba'               # sin mapeo
        Agregar-Lectura $e $mapeoPrueba 'modbus-01' 'holding:6' ([double]::MaxValue) $t 'prueba'  # no finito con factor 3600
        Agregar-Lectura $e $mapeoPrueba 'modbus-01' 'holding:20' 1 ([int64]::MinValue + 1) 'prueba'  # fuera de rango
        Agregar-Lectura $e $mapeoPrueba 'modbus-01' 'holding:24' 1 ([int64]::MinValue + 2) 'prueba'  # extremo admitido
        Agregar-Lectura $e $mapeoPrueba 'modbus-01' 'holding:28' 1 ([int64]::MaxValue) 'prueba'      # fuera de rango
        Igual $e.identidades.Count 8 'identidades'
        Igual $e.repetidas 1 'repetidas'
        Igual $e.conflictos.Count 1 'conflictos'
        Igual (@($e.no_validas | ForEach-Object { $_.motivo }) -join '; ') 'el origen no tiene entrada en el mapeo; la fuente no tiene mapeo; el valor escalado no es finito; timestamp fuera del rango de InfluxDB; timestamp fuera del rango de InfluxDB' 'no válidas'
        $puntos = Nuevo-Diccionario
        function P($Clave, $Unidad, $Valor) {
            if (-not $puntos.ContainsKey($Clave)) { $puntos[$Clave] = New-Object 'System.Collections.Generic.List[object]' }
            $puntos[$Clave].Add([pscustomobject]@{ unidad = $Unidad; valor = $Valor })
        }
        P "modbus-01|equipo-1|temperatura|$t" '°C' 23.5
        P "modbus-01|equipo-1|velocidad|$t" 'rad/s' (1200 * 0.10471975511965978)
        P "modbus-01|equipo-2|temperatura|$t" 'K' 30
        P "modbus-01|equipo-3|temperatura|$t" '°C' 40.1
        P "modbus-01|equipo-4|temperatura|$t" '°C' 50.00000000001
        P "modbus-01|equipo-5|temperatura|$t" '°C' 60
        P "modbus-01|equipo-7|temperatura|$([int64]::MinValue + 2)" '°C' 0.1
        $r = @(Comparar-Identidades $e $puntos 1e-9)
        Igual $r.Count 8 'filas comparadas (el conflicto queda en el denominador)'
        $estados = @($r | Sort-Object activo, variable | ForEach-Object { "$($_.activo)/$($_.variable)=$($_.estado)" }) -join ' '
        Igual $estados 'equipo-1/energia=falta equipo-1/temperatura=correcta equipo-1/velocidad=correcta equipo-2/temperatura=unidad distinta equipo-3/temperatura=valor distinto equipo-4/temperatura=correcta equipo-5/temperatura=conflicto equipo-7/temperatura=correcta' 'estados'
    }
    Prueba 'Comparar-Identidades con inicio de corrida: un timestamp anterior va a su propio estado aunque haya punto, salvo una publicación comprobada' {
        $e = Nuevo-Esperado
        Agregar-Lectura $e $mapeoPrueba 'modbus-01' 'holding:0' 235 1000 'entrada del núcleo'
        Agregar-Lectura $e $mapeoPrueba 'modbus-01' 'holding:4' 235 1000 'publicación comprobada'
        Agregar-Lectura $e $mapeoPrueba 'modbus-01' 'holding:8' 235 3000 'entrada del núcleo'
        $puntos = Nuevo-Diccionario
        foreach ($k in @('modbus-01|equipo-1|temperatura|1000', 'modbus-01|equipo-2|temperatura|1000', 'modbus-01|equipo-3|temperatura|3000')) {
            $puntos[$k] = New-Object 'System.Collections.Generic.List[object]'
            $puntos[$k].Add([pscustomobject]@{ unidad = '°C'; valor = 23.5 })
        }
        $estados = @(Comparar-Identidades $e $puntos 1e-9 2000 | Sort-Object activo | ForEach-Object { "$($_.activo)=$($_.estado)" }) -join ' '
        Igual $estados 'equipo-1=anterior al inicio equipo-2=correcta equipo-3=correcta' 'estados'
    }

    Remove-Item -LiteralPath $temporal -Recurse -Force
}

# ---------------------------------------------------------------------------
if ($Parte -ne 'funciones') {
    $proyecto = 'prueba-a11-herramientas'
    $red = 'prueba-a11-red'
    $alpine = 'alpine:3.24.4@sha256:f59abe656b692d901e184be3445e084786602108599d2a51d229c0f5a48c71bf'
    $mosquitto = 'eclipse-mosquitto:2.1.4-alpine@sha256:fa12172a051310efe5bcb7a6a11b77bd5faacb82cbacd7742aa758bf024fd8e4'
    $nats = 'nats:2.12.15-alpine@sha256:b270f5e2428354c0335612694d7dd2fb588148e567a5757fdff325ef9c9332e6'
    $influx = 'influxdb:1.13.2-alpine@sha256:4c5a9e4c2178365839e41c9d11dccd9690615873ee289127a07297a09884e91a'
    $natsBox = 'natsio/nats-box:0.20.1@sha256:dd57687c32199867bfc42823e935174f37754a4281de957d6717469948b5b18b'

    function Limpiar {
        $ids = @(docker ps -aq --filter "label=com.docker.compose.project=$proyecto" | Where-Object { $_ })
        $ids += @(docker ps -aq --filter "name=a11-captura-$proyecto" | Where-Object { $_ })
        if ($ids.Count -gt 0) { Ejecutar-Nativo { docker rm -f $ids } | Out-Null }
        Ejecutar-Nativo { docker network rm $red } | Out-Null
    }
    # Contenedor de juguete con las etiquetas de Compose que buscan los scripts.
    function Juguete([string]$Servicio, [string[]]$Opciones, [string]$Imagen, [string[]]$Comando) {
        $id = docker run -d --name "prueba-a11-$Servicio" --network $red --label "com.docker.compose.project=$proyecto" --label "com.docker.compose.service=$Servicio" @Opciones $Imagen @Comando
        Exigir-Exito "docker run de $Servicio"
        $id
    }
    # Lanza un script de captura en otro PowerShell y espera a que esté lista:
    # el archivo que deja el script cuando tcpdump escribió "listening on" o
    # cuando mosquitto_sub recibió el testigo. Sin esperas fijas. Leer Handle al
    # lanzarlo hace falta para que ExitCode tenga el código al terminar (si
    # no, en PowerShell 5.1 queda vacío).
    function Lanzar([string]$Script, [string]$Sub, [string[]]$Argumentos, [string]$ArchivoLista) {
        $base = [IO.Path]::GetFileNameWithoutExtension($Script)
        $p = Start-Process powershell.exe -ArgumentList (@('-NoProfile', '-File', (Join-Path $PSScriptRoot $Script)) + $Argumentos) `
            -RedirectStandardOutput (Join-Path $Sub "salida-$base.txt") -RedirectStandardError (Join-Path $Sub "errores-$base.txt") -PassThru -WindowStyle Hidden
        [void]$p.Handle
        $lista = Join-Path $Sub $ArchivoLista
        for ($k = 0; $k -lt 300; $k++) {
            if (Test-Path -LiteralPath $lista) { return $p }
            if ($p.HasExited) { throw "$Script terminó antes de quedar lista (código $($p.ExitCode)): $(Get-Content -Raw (Join-Path $Sub "errores-$base.txt"))" }
            Start-Sleep -Milliseconds 200
        }
        throw "$Script no quedó lista en 60 s"
    }
    # pcap sintético: Ethernet, IPv4 y TCP con PSH y ACK, sin sumas de control
    # (tshark no las valida por defecto). Cada segmento: origen, destino,
    # puerto de origen, puerto de destino, número de secuencia y datos.
    function Escribir-Pcap([string]$Ruta, $Segmentos) {
        $ms = New-Object IO.MemoryStream
        $w = New-Object IO.BinaryWriter($ms)
        $w.Write([uint32]2712847316); $w.Write([uint16]2); $w.Write([uint16]4)
        $w.Write([int32]0); $w.Write([uint32]0); $w.Write([uint32]65535); $w.Write([uint32]1)
        $n = 0
        foreach ($s in $Segmentos) {
            $n += 1
            $datos = [byte[]]$s.datos
            $total = 40 + $datos.Length
            $trama = New-Object 'System.Collections.Generic.List[byte]'
            $trama.AddRange([byte[]](2, 0, 0, 0, 0, 1, 2, 0, 0, 0, 0, 2, 8, 0))
            $trama.AddRange([byte[]](0x45, 0, [byte]($total -shr 8), [byte]($total -band 255), 0, 0, 0x40, 0, 64, 6, 0, 0))
            $trama.AddRange([byte[]]([Net.IPAddress]::Parse($s.origen).GetAddressBytes()))
            $trama.AddRange([byte[]]([Net.IPAddress]::Parse($s.destino).GetAddressBytes()))
            $seq = [uint32]$s.seq
            $trama.AddRange([byte[]]([byte]($s.po -shr 8), [byte]($s.po -band 255), [byte]($s.pd -shr 8), [byte]($s.pd -band 255),
                [byte](($seq -shr 24) -band 255), [byte](($seq -shr 16) -band 255), [byte](($seq -shr 8) -band 255), [byte]($seq -band 255),
                0, 0, 0, 1, 0x50, 0x18, 0xff, 0xff, 0, 0, 0, 0))
            $trama.AddRange($datos)
            $w.Write([uint32](1795700000 + $n)); $w.Write([uint32]0); $w.Write([uint32]$trama.Count); $w.Write([uint32]$trama.Count)
            $w.Write($trama.ToArray())
        }
        $w.Flush()
        [IO.File]::WriteAllBytes($Ruta, $ms.ToArray())
    }
    function Bytes([string]$Texto) { [Text.Encoding]::ASCII.GetBytes($Texto) }
    function Peticion([string]$Cuerpo) { "POST /lecturas HTTP/1.1`r`nHost: nucleo`r`nContent-Type: application/json`r`nContent-Length: $($Cuerpo.Length)`r`n`r`n$Cuerpo" }
    function Seg($Origen, $Destino, $Po, $Pd, $Seq, $Datos) { [pscustomobject]@{ origen = $Origen; destino = $Destino; po = $Po; pd = $Pd; seq = $Seq; datos = $Datos } }

    $ocupados = @(docker ps --filter publish=8086 -q) + @(docker ps --filter publish=8222 -q) | Where-Object { $_ }
    if ($ocupados.Count -gt 0) { throw 'Los puertos 8086 u 8222 están en uso: bajar el entorno principal y los ensayos antes de esta parte' }
    Limpiar
    Ejecutar-Nativo { docker network create $red } | Out-Null
    Exigir-Exito 'docker network create'
    $imagen = Preparar-Captura
    Escribir (Join-Path $Carpeta 'imagen-captura.txt') ("$imagen $(docker image inspect -f '{{.Id}}' $imagen)`n" + ((Ejecutar-Nativo { docker run --rm $imagen --version }) -join "`n") + "`n" +
        (@(Ejecutar-Nativo { docker run --rm --entrypoint tshark $imagen --version })[0]) + "`n")
    $absoluta = (Resolve-Path -LiteralPath $Carpeta).Path

    try {
        # pcaps sintéticos: casos que con tráfico real de juguete no se pueden
        # armar a voluntad.
        $sub = Subcarpeta 'pcap-sintetico'
        $a = '10.0.0.2'; $b = '10.0.0.3'; $s = '10.0.0.1'
        $modbus = @(
            Seg $a $s 40000 5020 1000 ([byte[]](0, 7, 0, 0, 0, 6, 1, 3, 0, 0, 0, 2))
            Seg $b $s 40001 5020 5000 ([byte[]](0, 7, 0, 0, 0, 6, 1, 3, 0, 4, 0, 2))
            Seg $s $b 5020 40001 9000 ([byte[]](0, 7, 0, 0, 0, 7, 1, 3, 4, 1, 144, 1, 145))
            Seg $s $a 5020 40000 7000 ([byte[]](0, 7, 0, 0, 0, 7, 1, 3, 4, 0, 100, 0, 101))
        )
        Escribir-Pcap (Join-Path $sub 'modbus-dos-conexiones.pcap') $modbus
        Prueba 'Modbus con tshark: dos conexiones con el mismo número de transacción no se cruzan' {
            $d = Registros-Modbus-De-Pcap (Join-Path $sub 'modbus-dos-conexiones.pcap') 5020
            $r = @($d.registros | Sort-Object { [int]$_.direccion } | ForEach-Object { "c$($_.conexion):t$($_.transaccion):$($_.direccion)=$($_.valor)" }) -join ' '
            Igual $r 'c0:t7:0=100 c0:t7:1=101 c1:t7:4=400 c1:t7:5=401' 'registros'
            Igual "$($d.problemas.Count) $($d.pedidos_sin_respuesta)" '0 0' 'problemas y pedidos sin respuesta'
        }
        # Copias TCP de un pedido (A12, escenario 3): el simulador se detiene
        # con el pedido 9 en curso y el kernel del adaptador lo retransmite.
        # Una captura pendiente de decodificar, como la deja capturar-red
        # cuando tshark falla, permite ver el estado efectivo con
        # decodificar-captura.ps1 y Estado-Captura.
        function Captura-Pendiente([string]$Sub, [string]$Nombre, $Segmentos) {
            Escribir-Pcap (Join-Path $Sub $Nombre) $Segmentos
            Escribir (Join-Path $Sub 'captura-adaptador-modbus.txt') ("servicio: adaptador-modbus`npcap: $Nombre`nproblemas de la captura: ninguno`n" +
                "decodificacion: pendiente (prueba)`ncompleta: no (decodificación pendiente)`n")
            $salida = Correr 'decodificar-captura.ps1' @('-Carpeta', $Sub, '-Servicio', 'adaptador-modbus')
            if ($LASTEXITCODE -ne 0) { throw "decodificar-captura falló: $($salida -join ' | ')" }
        }
        $pedido8 = [byte[]](0, 8, 0, 0, 0, 6, 1, 3, 0, 0, 0, 2)
        $respuesta8 = [byte[]](0, 8, 0, 0, 0, 7, 1, 3, 4, 0, 100, 0, 101)
        $pedido9 = [byte[]](0, 9, 0, 0, 0, 6, 1, 3, 0, 0, 0, 2)
        $sub = Subcarpeta 'modbus-copias-tcp'
        Captura-Pendiente $sub 'retransmision.pcap' @(
            Seg $a $s 40000 5020 1000 $pedido8
            Seg $s $a 5020 40000 7000 $respuesta8
            Seg $a $s 40000 5020 1012 $pedido9
            Seg $a $s 40000 5020 1012 $pedido9
            Seg $a $s 40000 5020 1012 $pedido9
        )
        Prueba 'Modbus con tshark: las copias TCP de un pedido ya capturado completo se cuentan aparte y la captura queda completa' {
            $r = @(Import-Csv -LiteralPath (Join-Path $sub 'registros-modbus.csv') -Encoding UTF8 | ForEach-Object { "t$($_.transaccion):$($_.direccion)=$($_.valor)" }) -join ' '
            Igual $r 't8:0=100 t8:1=101' 'registros'
            $c = @(Import-Csv -LiteralPath (Join-Path $sub 'copias-tcp-adaptador-modbus.csv') -Encoding UTF8 | ForEach-Object { "$($_.trama)<-$($_.trama_pedido):t$($_.transaccion)" }) -join ' '
            Igual $c '4<-3:t9 5<-3:t9' 'copias'
            $info = Join-Path $sub 'decodificacion-adaptador-modbus.txt'
            Igual (Linea $info 'problemas de decodificación:') 'problemas de decodificación: 0' 'problemas'
            Igual (Linea $info 'copias TCP de pedidos ya capturados (aparte):') 'copias TCP de pedidos ya capturados (aparte): 2' 'línea de copias'
            Igual (Linea $info 'pedidos sin respuesta al terminar:') 'pedidos sin respuesta al terminar: 1' 'pedidos sin respuesta'
            if (Test-Path -LiteralPath (Join-Path $sub 'problemas-adaptador-modbus.csv')) { throw 'escribió problemas-adaptador-modbus.csv' }
            Igual (Estado-Captura $sub 'captura-adaptador-modbus.txt') 'si' 'estado efectivo'
        }
        $sub = Subcarpeta 'modbus-datos-desconocidos'
        Captura-Pendiente $sub 'desconocidos.pcap' @(
            Seg $a $s 40000 5020 1000 $pedido8
            Seg $s $a 5020 40000 7000 $respuesta8
            Seg $a $s 40000 5020 1012 $pedido9
            # Misma conexión, dirección y secuencia que el pedido 9, con otro contenido.
            Seg $a $s 40000 5020 1012 ([byte[]](0, 9, 0, 0, 0, 6, 1, 3, 0, 4, 0, 2))
            # Copia exacta de una respuesta: la regla solo explica copias de pedidos.
            Seg $s $a 5020 40000 7000 $respuesta8
        )
        Prueba 'Modbus con tshark: datos con otro contenido en la misma secuencia, o la copia de una respuesta, siguen siendo problemas' {
            $p = @(Import-Csv -LiteralPath (Join-Path $sub 'problemas-adaptador-modbus.csv') -Encoding UTF8 | ForEach-Object { "$($_.trama): $($_.motivo)" }) -join '; '
            Igual $p '4: datos que no son Modbus/TCP; 5: datos que no son Modbus/TCP' 'problemas'
            if (Test-Path -LiteralPath (Join-Path $sub 'copias-tcp-adaptador-modbus.csv')) { throw 'escribió copias-tcp-adaptador-modbus.csv' }
            $info = Join-Path $sub 'decodificacion-adaptador-modbus.txt'
            Igual (Linea $info 'copias TCP de pedidos ya capturados (aparte):') 'copias TCP de pedidos ya capturados (aparte): 0' 'línea de copias'
            Empieza (Estado-Captura $sub 'captura-adaptador-modbus.txt') 'no (2 problemas de decodificación (datos que no son Modbus/TCP))' 'estado efectivo'
        }
        $sub = Subcarpeta 'modbus-pedido-en-dos-segmentos'
        Captura-Pendiente $sub 'fragmentos.pcap' @(
            Seg $a $s 40000 5020 1000 $pedido8
            Seg $s $a 5020 40000 7000 $respuesta8
            # El pedido 9 en dos segmentos (tshark lo rearma en el segundo) y
            # una copia del último fragmento: el segundo segmento no es una
            # unidad Modbus/TCP completa, así que no es original de nada.
            Seg $a $s 40000 5020 1012 ([byte[]](0, 9, 0, 0, 0, 6, 1, 3))
            Seg $a $s 40000 5020 1020 ([byte[]](0, 0, 0, 2))
            Seg $a $s 40000 5020 1020 ([byte[]](0, 0, 0, 2))
        )
        Prueba 'Modbus con tshark: la copia del último fragmento de un pedido en dos segmentos sigue siendo un problema' {
            $p = @(Import-Csv -LiteralPath (Join-Path $sub 'problemas-adaptador-modbus.csv') -Encoding UTF8 | ForEach-Object { "$($_.trama): $($_.motivo)" }) -join '; '
            Igual $p '5: datos que no son Modbus/TCP' 'problemas'
            if (Test-Path -LiteralPath (Join-Path $sub 'copias-tcp-adaptador-modbus.csv')) { throw 'escribió copias-tcp-adaptador-modbus.csv' }
            Empieza (Estado-Captura $sub 'captura-adaptador-modbus.txt') 'no (1 problemas de decodificación (datos que no son Modbus/TCP))' 'estado efectivo'
        }
        $sub = Subcarpeta 'modbus-salida-existente'
        Escribir-Pcap (Join-Path $sub 'retransmision.pcap') @(
            Seg $a $s 40000 5020 1000 $pedido8
            Seg $s $a 5020 40000 7000 $respuesta8
            Seg $a $s 40000 5020 1012 $pedido9
            Seg $a $s 40000 5020 1012 $pedido9
        )
        Escribir (Join-Path $sub 'captura-adaptador-modbus.txt') ("servicio: adaptador-modbus`npcap: retransmision.pcap`nproblemas de la captura: ninguno`n" +
            "decodificacion: pendiente (prueba)`ncompleta: no (decodificación pendiente)`n")
        Escribir (Join-Path $sub 'copias-tcp-adaptador-modbus.csv') "ya estaba`n"
        Prueba 'Decodificar-Pcap: si copias-tcp ya existe, se detiene antes de escribir registros-modbus.csv' {
            $salida = Correr 'decodificar-captura.ps1' @('-Carpeta', $sub, '-Servicio', 'adaptador-modbus')
            if ($LASTEXITCODE -eq 0) { throw 'decodificar-captura terminó bien con copias-tcp existente' }
            # Sin espacios: PowerShell puede partir el mensaje de error en líneas.
            if ((($salida -join '') -replace '\s', '') -notmatch 'copias-tcp-adaptador-modbus\.csvyaexiste') { throw "otro motivo: $($salida -join ' | ')" }
            foreach ($n in 'registros-modbus.csv', 'problemas-adaptador-modbus.csv', 'decodificacion-adaptador-modbus.txt') {
                if (Test-Path -LiteralPath (Join-Path $sub $n)) { throw "escribió $n" }
            }
            Igual ([IO.File]::ReadAllText((Join-Path $sub 'copias-tcp-adaptador-modbus.csv'))) "ya estaba`n" 'copias-tcp sin tocar'
        }
        $cuerpo = '{"fuente":"modbus-01","origen":"holding:0","valor":235,"timestamp":1794830400000000002}'
        $p = Peticion $cuerpo
        $corte = $p.Length - $cuerpo.Length + 4
        $http = @(
            # Una petición completa en otra conexión.
            Seg $a $s 41000 8080 1000 (Bytes $p)
            # Una conexión que la captura toma por la mitad: llega solo el final del cuerpo.
            Seg $b $s 41001 8080 3000 (Bytes $cuerpo.Substring(10))
            # Un segmento perdido en el medio de una petición.
            Seg '10.0.0.4' $s 41002 8080 5000 (Bytes $p.Substring(0, $corte))
            Seg '10.0.0.4' $s 41002 8080 (5000 + $corte + 7) (Bytes $p.Substring($corte + 7))
        )
        Escribir-Pcap (Join-Path $sub 'http-huerfano-y-perdido.pcap') $http
        Prueba 'HTTP con tshark: una lectura completa, y una conexión tomada por la mitad y un segmento perdido van a problemas' {
            $d = Lecturas-De-Pcap (Join-Path $sub 'http-huerfano-y-perdido.pcap') 8080
            Igual (@($d.lecturas | ForEach-Object { "$($_.origen)|$($_.timestamp)" }) -join ' ') 'holding:0|1794830400000000002' 'lecturas'
            $motivos = @($d.problemas | ForEach-Object { "c$($_.conexion): $($_.motivo)" } | Sort-Object) -join '; '
            Igual $motivos 'c1: datos que no forman una petición HTTP completa; c2: datos que no forman una petición HTTP completa; c2: datos que no forman una petición HTTP completa; c2: segmento previo no capturado' 'problemas'
        }

        # NATS e InfluxDB vacíos, con los puertos de la estación: los usan
        # publicar-mqtt (puntos previos), porcentaje-persistido y contadores.
        [void](Juguete 'nats' @('-p', '127.0.0.1:8222:8222') $nats @('-js', '-m', '8222'))
        [void](Juguete 'influxdb' @('-p', '127.0.0.1:8086:8086', '-e', 'INFLUXDB_DB=middleware', '-e', 'INFLUXDB_HTTP_LOG_ENABLED=false') $influx @())
        $listo = $false
        for ($k = 0; $k -lt 60 -and -not $listo; $k++) {
            Start-Sleep -Seconds 1
            try {
                $p = Invoke-WebRequest -UseBasicParsing "$InfluxUrl/ping"
                $h = Invoke-WebRequest -UseBasicParsing "$NatsMonitoreo/healthz"
                $listo = ($p.StatusCode -eq 204 -and $h.StatusCode -eq 200)
                if ($listo) { $listo = (@((Q 'SHOW DATABASES').values | ForEach-Object { $_[0] }) -contains 'middleware') }
            } catch { $listo = $false }
        }
        if (-not $listo) { throw 'NATS o InfluxDB de prueba no respondieron en 60 s' }
        function Escribir-Puntos([string[]]$Lineas) {
            $cuerpoPuntos = [Text.Encoding]::UTF8.GetBytes(($Lineas -join "`n") + "`n")
            $r = Invoke-WebRequest -UseBasicParsing -Method Post -Uri "$InfluxUrl/write?db=middleware" -Body $cuerpoPuntos -ContentType 'text/plain; charset=utf-8'
            if ($r.StatusCode -ne 204) { throw "La escritura de prueba en InfluxDB respondió $($r.StatusCode)" }
            Add-Content -LiteralPath (Join-Path $Carpeta 'puntos-influx.txt') -Value $Lineas -Encoding UTF8
        }
        function Ns-Ahora { [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() * 1000000 }

        # Servidor HTTP de juguete en el puerto del núcleo: acepta conexiones y
        # descarta lo que llega. El cliente manda cuerpos con la forma que
        # produce Go para internal/lectura. Entre una conexión y la siguiente el
        # servidor vuelve a lanzar nc -l: si el cliente llega antes, la conexión
        # se rechaza sin mandar nada y el cliente reintenta (el 30/11/2026 una de
        # las cuatro se perdió así y la prueba falló).
        Escribir (Join-Path $Carpeta 'servidor-http.sh') "while true; do nc -l -p 8080 > /dev/null; done`n"
        Escribir (Join-Path $Carpeta 'cliente-http.sh') @'
enviar() { n=0; until printf 'POST /lecturas HTTP/1.1\r\nHost: nucleo\r\nContent-Type: application/json\r\nContent-Length: %s\r\n\r\n%s' "${#1}" "$1" | nc -w 1 prueba-a11-nucleo 8080; do n=$((n+1)); [ $n -ge 20 ] && return 1; sleep 0.2; done; }
enviar '{"fuente":"modbus-01","origen":"holding:0","valor":235,"timestamp":1794830400000000000}'
enviar '{"fuente":"mqtt-01","origen":"planta/linea1/compresor-2:presion_bar","valor":1.25,"timestamp":1794830400250000000}'
enviar '{"fuente":"modbus-01","origen":"holding:0","valor":235,"timestamp":1794830400000000000}'
enviar '{"fuente":"modbus-01","origen":"holding:2","valor":-1.5e-7,"timestamp":-1}'
'@
        # El corte de la revisión de Codex: el primer segmento termina en {"fu.
        Escribir (Join-Path $Carpeta 'cliente-http-cortado.sh') @'
cuerpo='{"fuente":"modbus-01","origen":"holding:0","valor":235,"timestamp":1794830400000000001}'
{ printf 'POST /lecturas HTTP/1.1\r\nHost: nucleo\r\nContent-Length: %s\r\n\r\n%s' "${#cuerpo}" '{"fu'; sleep 1; printf '%s' 'ente":"modbus-01","origen":"holding:0","valor":235,"timestamp":1794830400000000001}'; } | nc -w 2 prueba-a11-nucleo 8080
'@
        [void](Juguete 'nucleo' @('-v', "${absoluta}:/t") $alpine @('sh', '/t/servidor-http.sh'))

        foreach ($caso in @(@('http-completa', 'cliente-http.sh'), @('http-cortada', 'cliente-http-cortado.sh'))) {
            $sub = Subcarpeta $caso[0]
            $proceso = Lanzar 'capturar-red.ps1' $sub @('-Carpeta', $sub, '-Proyecto', $proyecto, '-Servicio', 'nucleo', '-DuracionSegundos', '10') 'captura-nucleo-lista.txt'
            Ejecutar-Nativo { docker run --rm --network $red -v "${absoluta}:/t" $alpine sh "/t/$($caso[1])" } | Out-Null
            $proceso.WaitForExit()
            $codigo = $proceso.ExitCode
            if ($caso[0] -eq 'http-completa') {
                Prueba 'capturar-red (nucleo) con un servidor de juguete: captura completa y cuatro lecturas exactas' {
                    Igual $codigo 0 'código de capturar-red'
                    $info = Join-Path $sub 'captura-nucleo.txt'
                    Igual (Linea $info 'completa:') 'completa: si' 'completa'
                    Igual (Linea $info 'codigo de salida:') 'codigo de salida: 0' 'código de tcpdump'
                    Igual (Linea $info 'paquetes descartados por el kernel:') 'paquetes descartados por el kernel: 0' 'descartados'
                    Empieza (Linea $info 'version de tshark:') 'version de tshark: TShark (Wireshark) 4.6.9' 'versión de tshark'
                    $l = @(Import-Csv -LiteralPath (Join-Path $sub 'lecturas-nucleo.csv') -Encoding UTF8 | ForEach-Object { "$($_.fuente)|$($_.origen)|$($_.valor)|$($_.timestamp)" })
                    Igual ($l -join ' ') 'modbus-01|holding:0|235|1794830400000000000 mqtt-01|planta/linea1/compresor-2:presion_bar|1.25|1794830400250000000 modbus-01|holding:0|235|1794830400000000000 modbus-01|holding:2|-1.5e-7|-1' 'lecturas'
                    if (-not (Test-Path -LiteralPath (Join-Path $sub 'captura-nucleo.pcap.gz'))) { throw 'falta el pcap comprimido' }
                    if (Test-Path -LiteralPath (Join-Path $sub 'captura-nucleo.pcap')) { throw 'quedó el pcap sin comprimir' }
                }
            } else {
                Prueba 'capturar-red (nucleo) con el cuerpo cortado después de {"fu: tshark rearma la lectura y la captura queda completa' {
                    Igual $codigo 0 'código de capturar-red'
                    $info = Join-Path $sub 'captura-nucleo.txt'
                    Igual (Linea $info 'completa:') 'completa: si' 'completa'
                    $l = @(Import-Csv -LiteralPath (Join-Path $sub 'lecturas-nucleo.csv') -Encoding UTF8 | ForEach-Object { "$($_.origen)|$($_.valor)|$($_.timestamp)" })
                    Igual ($l -join ' ') 'holding:0|235|1794830400000000001' 'lecturas'
                    Igual (Linea $info 'tramas:') 'tramas: 2' 'tramas'
                }
            }
        }

        # Simulador Modbus de juguete: dos conexiones, la primera responde a un
        # pedido de 4 registros desde 0 y la segunda con una excepción.
        Escribir (Join-Path $Carpeta 'servidor-modbus.sh') @'
{ sleep 0.5; printf '\000\001\000\000\000\013\001\003\010\000\353\004\260\000\001\000\002'; sleep 1; } | nc -l -p 5020 > /dev/null
{ sleep 0.5; printf '\000\002\000\000\000\003\001\203\002'; sleep 1; } | nc -l -p 5020 > /dev/null
sleep 3600
'@
        Escribir (Join-Path $Carpeta 'cliente-modbus.sh') @'
{ printf '\000\001\000\000\000\006\001\003\000\000\000\004'; sleep 2; } | nc -w 3 prueba-a11-simulador-modbus 5020 > /dev/null
{ printf '\000\002\000\000\000\006\001\003\000\004\000\002'; sleep 2; } | nc -w 3 prueba-a11-simulador-modbus 5020 > /dev/null
'@
        [void](Juguete 'simulador-modbus' @('-v', "${absoluta}:/t") $alpine @('sh', '/t/servidor-modbus.sh'))
        $sub = Subcarpeta 'modbus'
        $proceso = Lanzar 'capturar-red.ps1' $sub @('-Carpeta', $sub, '-Proyecto', $proyecto, '-Servicio', 'simulador-modbus', '-DuracionSegundos', '10') 'captura-simulador-modbus-lista.txt'
        Ejecutar-Nativo { docker run --rm --network $red -v "${absoluta}:/t" $alpine sh /t/cliente-modbus.sh } | Out-Null
        $proceso.WaitForExit()
        $codigo = $proceso.ExitCode
        Prueba 'capturar-red (simulador-modbus) con un servidor de juguete: cuatro registros unidos a su pedido y la excepción informada' {
            Igual $codigo 0 'código de capturar-red'
            $r = @(Import-Csv -LiteralPath (Join-Path $sub 'registros-modbus.csv') -Encoding UTF8 | ForEach-Object { "$($_.transaccion):$($_.direccion)=$($_.valor)" })
            Igual ($r -join ' ') '1:0=235 1:1=1200 1:2=1 1:3=2' 'registros'
            $p = @(Import-Csv -LiteralPath (Join-Path $sub 'problemas-simulador-modbus.csv') -Encoding UTF8)
            Igual "$($p.Count) $($p[0].motivo)" '1 excepción Modbus 2 (transacción 2)' 'problemas'
            Igual (Linea (Join-Path $sub 'captura-simulador-modbus.txt') 'completa:') 'completa: no (1 problemas de decodificación (excepción Modbus 2 (transacción 2)))' 'completa'
        }

        # Mosquitto de juguete (configuración por defecto: solo escucha
        # adentro del contenedor, que es donde corren mosquitto_sub y _pub).
        [void](Juguete 'mosquitto' @() $mosquitto @())
        $sub = Subcarpeta 'mqtt'
        $proceso = Lanzar 'capturar-mqtt.ps1' $sub @('-Carpeta', $sub, '-Proyecto', $proyecto, '-DuracionSegundos', '40') 'mqtt-broker-lista.txt'
        $payloads = [ordered]@{
            'ejemplo-a5' = '{"ts":"2026-11-16T09:00:00.250-03:00","presion_bar":1.25,"en_marcha":true}'
            'ejemplo-a5-repetido' = '{"ts":"2026-11-16T09:00:00.250-03:00","presion_bar":1.25,"en_marcha":true}'
            'timestamp-invalido' = '{"ts":"2026-11-16 09:00:00","presion_bar":1.25,"en_marcha":true}'
        }
        # publicar-mqtt se llama en este mismo PowerShell, como en un ensayo.
        $publicar = Join-Path $PSScriptRoot 'publicar-mqtt.ps1'
        $salidasPub = @()
        foreach ($n in $payloads.Keys) {
            $repeticion = ''
            if ($n -eq 'ejemplo-a5-repetido') { $repeticion = 'ejemplo-a5' }
            try { $salidasPub += & $publicar -Carpeta $sub -Proyecto $proyecto -Nombre $n -Topic 'planta/linea1/compresor-2' -Payload $payloads[$n] -RepeticionDe $repeticion }
            catch { $salidasPub += "falló: $($_.Exception.Message)" }
        }
        Escribir (Join-Path $sub 'salida-publicar-mqtt.txt') (($salidasPub -join "`n") + "`n")
        $proceso.WaitForExit()
        $codigo = $proceso.ExitCode
        Prueba 'capturar-mqtt lista por el testigo y publicar-mqtt: tres payloads recibidos byte por byte, testigos apartados' {
            Igual $codigo 0 'código de capturar-mqtt'
            $info = Join-Path $sub 'mqtt-broker-info.txt'
            Igual (Linea $info 'completa:') 'completa: si' 'completa'
            Igual (Linea $info 'codigo de salida:') 'codigo de salida: 27' 'código de mosquitto_sub'
            Igual (Linea $info 'mensajes:') 'mensajes: 3' 'mensajes sin testigos'
            $lineas = @([IO.File]::ReadAllLines((Join-Path $sub 'mqtt-broker.txt'), [Text.Encoding]::UTF8) | Where-Object { $_ -cnotmatch (' ' + [regex]::Escape($TopicTestigo) + ' ') })
            if (@([IO.File]::ReadAllLines((Join-Path $sub 'mqtt-broker.txt'), [Text.Encoding]::UTF8) | Where-Object { $_ -cmatch (' ' + [regex]::Escape($TopicTestigo) + ' ') }).Count -lt 1) { throw 'no quedó ningún testigo en la captura' }
            Igual $lineas.Count 3 'mensajes'
            $i = 0
            foreach ($n in $payloads.Keys) {
                if ($lineas[$i] -cnotmatch ('\A\d+\.\d{9} planta/linea1/compresor-2 ' + [regex]::Escape($payloads[$n]) + '\z')) { throw "el mensaje $i no coincide: $($lineas[$i])" }
                Igual ([IO.File]::ReadAllText((Join-Path $sub "payload-$n.json"))) $payloads[$n] "archivo $n"
                $i += 1
            }
            $pub = @(Import-Csv -LiteralPath (Join-Path $sub 'publicaciones.csv') -Encoding UTF8)
            Igual (@($pub | ForEach-Object { "$($_.archivo)/$($_.identidades_sin_puntos_previos)/$($_.repeticion_de)" }) -join ' ') 'payload-ejemplo-a5.json/2/ payload-ejemplo-a5-repetido.json/0/ejemplo-a5 payload-timestamp-invalido.json/0/' 'publicaciones'
            Igual $pub[0].sha256 (Get-FileHash -LiteralPath (Join-Path $sub 'payload-ejemplo-a5.json') -Algorithm SHA256).Hash 'sha256'
        }
        $tPrevio = (Ns-Ahora) + 345678
        Escribir-Puntos @("telemetria,activo=compresor-5,fuente=mqtt-01,unidad=kPa,variable=presion valor=110 $tPrevio")
        Prueba 'publicar-mqtt no publica si una identidad del payload ya tiene puntos en InfluxDB' {
            Falla-Con { & $publicar -Carpeta $sub -Proyecto $proyecto -Nombre 'con-puntos-previos' -Topic 'planta/linea1/compresor-5' -Payload ('{"ts":"' + (Rfc3339-De-Ns $tPrevio) + '","presion_bar":1.1}') } '1 identidades ya tienen puntos en InfluxDB'
        }
        Prueba 'publicar-mqtt no acepta como repetición un payload distinto' {
            Falla-Con { & $publicar -Carpeta $sub -Proyecto $proyecto -Nombre 'repeticion-distinta' -Topic 'planta/linea1/compresor-2' -Payload '{"ts":"2026-11-16T09:00:00.250-03:00","presion_bar":1.3}' -RepeticionDe 'ejemplo-a5' } 'no es igual, byte por byte'
        }
        Prueba 'publicar-mqtt no sobrescribe un payload de la misma corrida' {
            Falla-Con { & $publicar -Carpeta $sub -Proyecto $proyecto -Nombre 'ejemplo-a5' -Topic 'planta/linea1/compresor-2' -Payload '{}' } 'ya existe y no se sobrescribe'
            Igual ([IO.File]::ReadAllText((Join-Path $sub 'payload-ejemplo-a5.json'))) $payloads['ejemplo-a5'] 'archivo intacto'
        }

        # Porcentaje persistido. El stream y el consumidor llevan los nombres
        # que busca el cierre; el piso de confirmación se comporta igual con
        # cualquier retención. Un "adaptador" quieto hace que el cierre exija
        # su muestra de contadores con pendientes en 0, y el "simulador"
        # Modbus de juguete se detiene antes.
        $idNats = (Contenedor $proyecto 'nats').Id
        function NatsBox([string[]]$Argumentos) {
            Ejecutar-Nativo { docker run --rm --network "container:$idNats" $natsBox nats -s nats://127.0.0.1:4222 @Argumentos }
            Exigir-Exito "nats $($Argumentos -join ' ')"
        }
        NatsBox @('stream', 'add', 'TELEMETRIA', '--subjects', 'telemetria.>', '--storage', 'file', '--defaults') | Out-Null
        NatsBox @('consumer', 'add', 'TELEMETRIA', 'persistencia', '--pull', '--ack', 'explicit', '--defaults') | Out-Null
        [void](Juguete 'adaptador-modbus' @() $alpine @('sleep', '3600'))
        Ejecutar-Nativo { docker stop prueba-a11-simulador-modbus } | Out-Null
        Exigir-Exito 'docker stop del simulador de juguete'
        function Muestra-Adaptador([int]$Pendientes) {
            # Margen por la diferencia entre el reloj de la estación y el de Docker.
            Start-Sleep -Seconds 1
            Escribir-Puntos @("contadores,componente=adaptador-modbus-01 leidas=100i,pendientes=${Pendientes}i,arranque=17i $(Ns-Ahora)")
        }
        Muestra-Adaptador 0

        $T = (Ns-Ahora) + 123457
        $T2 = $T + 1000
        $tA5 = [int64]1794830400250000000
        $velocidad = Texto-Real (1200 * 0.10471975511965978)
        Escribir-Puntos @(
            "telemetria,activo=equipo-1,fuente=modbus-01,unidad=°C,variable=temperatura valor=23.5 $T"
            "telemetria,activo=equipo-1,fuente=modbus-01,unidad=rad/s,variable=velocidad valor=$velocidad $T"
            "telemetria,activo=equipo-2,fuente=modbus-01,unidad=K,variable=temperatura valor=30 $T"
            "telemetria,activo=equipo-3,fuente=modbus-01,unidad=°C,variable=temperatura valor=40.1 $T"
            "telemetria,activo=equipo-4,fuente=modbus-01,unidad=°C,variable=temperatura valor=50.00000000001 $T"
            "telemetria,activo=equipo-5,fuente=modbus-01,unidad=°C,variable=temperatura valor=60 $T"
            "telemetria,activo=equipo-6,fuente=modbus-01,unidad=°C,variable=temperatura valor=70 $($T - 10000000000)"
            "telemetria,activo=compresor-2,fuente=mqtt-01,unidad=kPa,variable=presion valor=125 $T2"
            "telemetria,activo=compresor-2,fuente=mqtt-01,unidad=1,variable=en_marcha valor=1 $T2"
            "telemetria,activo=compresor-2,fuente=mqtt-01,unidad=kPa,variable=presion valor=125 $tA5"
            "telemetria,activo=compresor-2,fuente=mqtt-01,unidad=1,variable=en_marcha valor=1 $tA5"
        )
        $payloadT2 = '{"ts":"' + (Rfc3339-De-Ns $T2) + '","presion_bar":1.25,"en_marcha":true}'
        $payloadA5 = '{"ts":"2026-11-16T09:00:00.250-03:00","presion_bar":1.25,"en_marcha":true}'

        # Capturas inventadas, con la forma que dejan capturar-red, capturar-mqtt
        # y publicar-mqtt. El inicio de la corrida queda 2 s antes de T.
        function Preparar-Porcentaje([string]$Nombre, [hashtable]$Extra = @{}) {
            $s = Subcarpeta $Nombre
            $inicio = Hora-De-Ns ($T - 2000000000)
            $completa = 'completa: si'
            if ($Extra.completa) { $completa = $Extra.completa }
            Escribir (Join-Path $s 'captura-nucleo.txt') "servicio: nucleo (datos inventados para la prueba)`ninicio: $inicio (orden de arranque)`n$completa`n"
            Escribir (Join-Path $s 'mqtt-broker-info.txt') "datos inventados para la prueba`ninicio: $inicio`ncompleta: si`n"
            $filas = @(
                @('holding:0', '235', $T), @('holding:0', '235', $T), @('holding:1', '1200', $T), @('holding:2', '100', $T), @('holding:4', '300', $T),
                @('holding:8', '400', $T), @('holding:12', '500', $T), @('holding:3', '7', $T)
            )
            if ($Extra.conflicto) { $filas += , @('holding:16', '600', $T); $filas += , @('holding:16', '601', $T) }
            if ($Extra.anterior) { $filas += , @('holding:20', '700', ($T - 10000000000)) }
            $csv = @($filas | ForEach-Object { [pscustomobject]@{ captura_ns = '0'; hora_captura = ''; trama = '0'; conexion = '0'; fuente = 'modbus-01'; origen = $_[0]; valor = $_[1]; timestamp = [string]$_[2] } })
            $csv += [pscustomobject]@{ captura_ns = '0'; hora_captura = ''; trama = '0'; conexion = '0'; fuente = 'mqtt-01'; origen = 'planta/linea1/compresor-2:presion_bar'; valor = '1.25'; timestamp = [string]$T2 }
            $csv | Export-Csv -LiteralPath (Join-Path $s 'lecturas-nucleo.csv') -NoTypeInformation -Encoding UTF8
            $broker = @(
                "1795715214.917578061 $TopicTestigo testigo 1"
                "1795715214.917578061 planta/linea1/compresor-2 $payloadT2"
                "1795715215.917578061 planta/linea1/compresor-2 {`"ts`":`"2026-11-16 09:00:00`",`"presion_bar`":1.25,`"en_marcha`":true}"
                "1795715216.917578061 planta/linea1/compresor-2 $payloadA5"
            )
            if ($Extra.noInterpretado) { $broker += "1795715217.917578061 planta/linea1/compresor-3 {`"ts`":`"$(Rfc3339-De-Ns $T2)`",`"presion_bar`":1.25,`"Presion_bar`":2}" }
            Escribir (Join-Path $s 'mqtt-broker.txt') (($broker -join "`n") + "`n")
            if (-not $Extra.sinPublicacion) {
                Escribir (Join-Path $s 'payload-ejemplo-a5.json') $payloadA5
                [pscustomobject]@{ hora = ''; topic = 'planta/linea1/compresor-2'; archivo = 'payload-ejemplo-a5.json'; bytes = '0'; sha256 = ''; identidades_sin_puntos_previos = '2'; repeticion_de = '' } |
                    Export-Csv -LiteralPath (Join-Path $s 'publicaciones.csv') -NoTypeInformation -Encoding UTF8
            }
            $s
        }
        function Porcentaje([string]$Sub, [string[]]$Mas = @()) {
            $salida = Correr 'porcentaje-persistido.ps1' (@('-Carpeta', $Sub, '-Proyecto', $proyecto, '-EsperaMaximaSegundos', '4') + $Mas)
            $c = $LASTEXITCODE
            Escribir (Join-Path $Sub 'salida-porcentaje.txt') (($salida -join "`n") + "`n")
            $c
        }

        $sub = Preparar-Porcentaje 'porcentaje'
        $codigo = Porcentaje $sub
        Prueba 'porcentaje-persistido con puntos inventados: numerador, denominador, estados, testigo apartado, publicación comprobada y cruce' {
            Igual $codigo 0 'código'
            $txt = Join-Path $sub 'porcentaje.txt'
            Igual (Linea $txt 'estado:') 'estado: observado' 'estado'
            Igual (Linea $txt 'cierre:') 'cierre: alcanzado, secuencia objetivo 0' 'cierre'
            Empieza (Linea $txt 'modbus-01:') 'modbus-01: 3 de 6 identidades esperadas, 50 % (falta: 1, unidad distinta: 1, valor distinto: 1, conflicto: 0, anterior al inicio: 0)' 'modbus-01'
            Empieza (Linea $txt 'mqtt-01:') 'mqtt-01: 4 de 4 identidades esperadas, 100 % (falta: 0, unidad distinta: 0, valor distinto: 0, conflicto: 0, anterior al inicio: 0)' 'mqtt-01'
            Igual (Linea $txt 'total:') 'total: 7 de 10 identidades esperadas, 70 % (falta: 1, unidad distinta: 1, valor distinto: 1, conflicto: 0, anterior al inicio: 0)' 'total'
            Igual (Linea $txt 'procedencia:') 'procedencia: lecturas a la entrada del núcleo 9; mensajes del broker 3 (más 1 testigos de la captura, apartados)' 'procedencia'
            Igual (Linea $txt 'cruce MQTT:') 'cruce MQTT: 3 solo en el broker, 0 solo a la entrada del núcleo' 'cruce'
            $u = @(Import-Csv -LiteralPath (Join-Path $sub 'persistido.csv') -Encoding UTF8 | Where-Object { $_.activo -eq 'equipo-1' -and $_.variable -eq 'temperatura' })
            Igual "$($u[0].unidad) $($u[0].unidad_encontrada) $($u[0].estado)" '°C °C correcta' 'unidad leída en UTF-8'
            $c = @(Import-Csv -LiteralPath (Join-Path $sub 'cierre.csv') -Encoding UTF8 | ForEach-Object { $_.paso } | Select-Object -Unique) -join ', '
            Igual $c 'simulador, adaptador, piso de confirmación' 'pasos del cierre'
        }
        $sub = Preparar-Porcentaje 'porcentaje-conflicto' @{ conflicto = $true }
        $codigo = Porcentaje $sub
        Prueba 'porcentaje-persistido con dos valores para la misma identidad: el conflicto queda en el denominador y el resultado INCONCLUSO' {
            Igual $codigo 0 'código'
            $txt = Join-Path $sub 'porcentaje.txt'
            Igual (Linea $txt 'estado:') 'estado: INCONCLUSO: 1 identidades en conflicto (la misma identidad con dos valores)' 'estado'
            Empieza (Linea $txt 'modbus-01:') 'modbus-01: 3 de 7 identidades esperadas' 'modbus-01'
        }
        $sub = Preparar-Porcentaje 'porcentaje-anterior' @{ anterior = $true }
        $codigo = Porcentaje $sub
        Prueba 'porcentaje-persistido con un timestamp anterior al inicio de la corrida: INCONCLUSO aunque el punto exista' {
            Igual $codigo 0 'código'
            Empieza (Linea (Join-Path $sub 'porcentaje.txt') 'estado:') 'estado: INCONCLUSO: 1 identidades con timestamp anterior al inicio de la corrida' 'estado'
        }
        $sub = Preparar-Porcentaje 'porcentaje-sin-publicacion' @{ sinPublicacion = $true }
        $codigo = Porcentaje $sub
        Prueba 'porcentaje-persistido con el ejemplo de A5 sin publicación comprobada: sus dos identidades son anteriores al inicio' {
            Igual $codigo 0 'código'
            Empieza (Linea (Join-Path $sub 'porcentaje.txt') 'estado:') 'estado: INCONCLUSO: 2 identidades con timestamp anterior al inicio de la corrida' 'estado'
        }
        $sub = Preparar-Porcentaje 'porcentaje-no-interpretado' @{ noInterpretado = $true }
        $codigo = Porcentaje $sub
        Prueba 'porcentaje-persistido con un payload que el script no puede leer: lo informa y queda INCONCLUSO' {
            Igual $codigo 0 'código'
            Igual (Linea (Join-Path $sub 'porcentaje.txt') 'estado:') 'estado: INCONCLUSO: 1 mensajes del broker que el script no pudo interpretar' 'estado'
            Igual @(Import-Csv -LiteralPath (Join-Path $sub 'no-interpretados.csv') -Encoding UTF8).Count 1 'no interpretados'
        }
        $sub = Preparar-Porcentaje 'porcentaje-captura-incompleta' @{ completa = 'completa: no (el kernel descartó 3 paquetes)' }
        $codigo = Porcentaje $sub
        Prueba 'porcentaje-persistido corta si la captura del núcleo no está completa' {
            if ($codigo -eq 0) { throw 'terminó bien y no debía' }
            if (Test-Path -LiteralPath (Join-Path $sub 'porcentaje.txt')) { throw 'escribió un porcentaje' }
        }
        Ejecutar-Nativo { docker start prueba-a11-simulador-modbus } | Out-Null
        $sub = Preparar-Porcentaje 'porcentaje-simulador-corriendo'
        $codigo = Porcentaje $sub
        Ejecutar-Nativo { docker stop prueba-a11-simulador-modbus } | Out-Null
        Prueba 'porcentaje-persistido con un simulador corriendo: INCONCLUSO' {
            Igual $codigo 0 'código'
            Igual (Linea (Join-Path $sub 'porcentaje.txt') 'estado:') 'estado: INCONCLUSO: el simulador-modbus sigue corriendo: puede quedar telemetría sin entregar' 'estado'
        }
        Muestra-Adaptador 3
        $sub = Preparar-Porcentaje 'porcentaje-pendientes'
        $codigo = Porcentaje $sub
        Prueba 'porcentaje-persistido con lecturas pendientes en el adaptador después de detener los simuladores: INCONCLUSO' {
            Igual $codigo 0 'código'
            Igual (Linea (Join-Path $sub 'porcentaje.txt') 'estado:') 'estado: INCONCLUSO: adaptador-modbus-01 no informó pendientes en 0 después de detener los simuladores (pendientes 3 en la última muestra)' 'estado'
        }
        Muestra-Adaptador 0
        # Un mensaje en el stream que nadie confirma: el piso no alcanza la
        # secuencia objetivo y el resultado tiene que quedar INCONCLUSO.
        NatsBox @('pub', 'telemetria.prueba', 'sin-confirmar') | Out-Null
        $sub = Preparar-Porcentaje 'porcentaje-sin-cierre'
        $codigo = Porcentaje $sub
        Prueba 'porcentaje-persistido queda INCONCLUSO si la persistencia no confirmó todo el stream' {
            Igual $codigo 0 'código'
            Igual (Linea (Join-Path $sub 'porcentaje.txt') 'estado:') 'estado: INCONCLUSO: la persistencia no confirmó hasta la secuencia 1 en 4 s' 'estado'
        }

        # contadores.ps1 mira el último minuto: la muestra se escribe justo antes.
        Escribir-Puntos @("contadores,componente=nucleo recibidas=5i,publicadas=4i,rechazadas=1i,arranque=17i $(Ns-Ahora)")
        $sub = Subcarpeta 'contadores'
        $salida = Correr 'contadores.ps1' @('-Carpeta', $sub, '-Proyecto', $proyecto, '-Momento', 'inicio')
        $codigo = $LASTEXITCODE
        Escribir (Join-Path $sub 'salida-contadores.txt') (($salida -join "`n") + "`n")
        Prueba 'contadores guarda la última muestra en formato largo' {
            Igual $codigo 0 'código'
            $f = @(Import-Csv -LiteralPath (Join-Path $sub 'contadores-inicio.csv') -Encoding UTF8 | Where-Object { $_.componente -eq 'nucleo' } | Sort-Object campo | ForEach-Object { "$($_.campo)=$($_.valor)" })
            Igual ($f -join ' ') 'arranque=17 publicadas=4 rechazadas=1 recibidas=5' 'filas del núcleo'
        }
    } finally {
        Limpiar
    }
}

$resultados | Set-Content -LiteralPath $rutaResultados -Encoding UTF8
$resultados
$fallas = @($resultados | Where-Object { $_.StartsWith('FALLA') }).Count
"$($resultados.Count) casos, $fallas fallas"
if ($fallas -gt 0) { exit 1 }
