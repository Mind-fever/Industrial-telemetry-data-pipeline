# Foto de los contenedores de un proyecto de A11 y comparación con una foto
# anterior. Se guarda junto a la evidencia porque es como se armaron las
# fotos de esta corrida; usa los scripts del paso 1 (scripts/, commit 2c47235).
#
# Escribe <Nombre>.csv con, por contenedor: servicio, ID, imagen, ID de
# imagen, arranque (State.StartedAt), detención anterior (State.FinishedAt),
# reinicios y montajes. Con -Anterior, escribe además <Nombre>-comparacion.txt:
# para cada servicio, si el ID de contenedor y el de imagen son los mismos y
# si el arranque cambió. Las dos fotos muestran qué servicio volvió a arrancar
# entre una y otra, no cuántas veces arrancó.
#
#   .\foto-contenedores.ps1 -Carpeta $c -Nombre contenedores-despues-del-reinicio -Anterior contenedores-antes.csv
param(
    [Parameter(Mandatory)] [string]$Carpeta,
    [Parameter(Mandatory)] [ValidatePattern('^[a-z0-9-]+$')] [string]$Nombre,
    [string]$Anterior = '',
    [string]$Proyecto = 'ensayo-a11',
    [string]$Scripts = 'C:\Repos\Industrial-telemetry-data-pipeline-main\scripts'
)
. (Join-Path $Scripts 'comun.ps1')
Comprobar-Carpeta $Carpeta
$ruta = Archivo $Carpeta "$Nombre.csv"
$rutaComparacion = $null
if ($Anterior) { $rutaComparacion = Archivo $Carpeta "$Nombre-comparacion.txt" }

$foto = @(Contenedores $Proyecto | Sort-Object { $_.Config.Labels.'com.docker.compose.service' } | ForEach-Object {
    [pscustomobject]@{
        hora = Hora; servicio = $_.Config.Labels.'com.docker.compose.service'; contenedor = $_.Id; imagen = $_.Config.Image
        id_imagen = $_.Image; estado = $_.State.Status; arranque = $_.State.StartedAt; detencion_anterior = $_.State.FinishedAt
        reinicios = $_.RestartCount; montajes = (($_.Mounts | ForEach-Object { $_.Source + ' -> ' + $_.Destination }) -join '; ')
    }
})
$foto | Export-Csv -LiteralPath $ruta -NoTypeInformation -Encoding UTF8

if ($Anterior) {
    $antes = @{}
    foreach ($f in (Import-Csv -LiteralPath (Join-Path $Carpeta $Anterior) -Encoding UTF8)) { $antes[$f.servicio] = $f }
    $lineas = New-Object 'System.Collections.Generic.List[string]'
    $lineas.Add("comparación de $Nombre.csv con $Anterior ($(Hora))")
    $lineas.Add('Muestra qué servicio volvió a arrancar entre las dos fotos, no cuántas veces arrancó.')
    foreach ($f in $foto) {
        $a = $antes[$f.servicio]
        if (-not $a) { $lineas.Add("$($f.servicio): nuevo (no estaba en $Anterior)"); continue }
        $contenedor = 'distinto'; if ($a.contenedor -ceq $f.contenedor) { $contenedor = 'mismo' }
        $imagen = 'distinta'; if ($a.id_imagen -ceq $f.id_imagen) { $imagen = 'misma' }
        $arranque = "nuevo ($($a.arranque) -> $($f.arranque))"; if ($a.arranque -ceq $f.arranque) { $arranque = "el mismo ($($f.arranque))" }
        $lineas.Add("$($f.servicio): contenedor $contenedor, imagen $imagen, arranque $arranque")
    }
    foreach ($s in $antes.Keys) { if (-not ($foto | Where-Object { $_.servicio -ceq $s })) { $lineas.Add("${s}: ya no está") } }
    [IO.File]::WriteAllLines($rutaComparacion, [string[]]$lineas, (New-Object Text.UTF8Encoding($false)))
    $lineas
}
