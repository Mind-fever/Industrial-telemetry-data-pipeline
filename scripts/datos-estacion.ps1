# Registra el equipo y el Docker con que se mide una corrida de A13 (A4, 4.7;
# recomendación 3 de Román al aprobar A4: dejar explícito que las pruebas
# corren sobre otra arquitectura que el dispositivo de referencia).
#
# Solo el equipo y Docker: procesador, núcleos, memoria, recursos asignados a
# Docker, kernel de la máquina de Docker (WSL), versión de cgroup y
# arquitectura de cada imagen del proyecto. El banco y la energía se
# comprueban antes de cada corrida, pero no se guardan en el repositorio
# (decisión de Santiago, 02/12/2026).
#
# Archivo: estacion.txt.
#
#   .\scripts\datos-estacion.ps1 -Carpeta $c -Proyecto ensayo-a13-1
param(
    [Parameter(Mandatory)] [string]$Carpeta,
    [Parameter(Mandatory)] [string]$Proyecto
)
. $PSScriptRoot\comun.ps1
Comprobar-Carpeta $Carpeta
$ruta = Archivo $Carpeta 'estacion.txt'

$cpu = @(Get-CimInstance Win32_Processor)
$equipo = Get-CimInstance Win32_ComputerSystem
$so = Get-CimInstance Win32_OperatingSystem
$info = Ejecutar-Nativo { docker info --format '{{.ServerVersion}}|{{.OperatingSystem}}|{{.KernelVersion}}|{{.Architecture}}|{{.NCPU}}|{{.MemTotal}}|{{.CgroupVersion}}|{{.CgroupDriver}}' }
Exigir-Exito 'docker info'
$p = ($info -join '').Split('|')

$lineas = New-Object System.Collections.Generic.List[string]
$lineas.Add("hora: $(Hora)")
foreach ($c in $cpu) { $lineas.Add("procesador: $($c.Name.Trim()), $($c.NumberOfCores) núcleos, $($c.NumberOfLogicalProcessors) hilos, $($c.MaxClockSpeed) MHz nominales") }
$lineas.Add("memoria del equipo: $(Texto-Real ([Math]::Round($equipo.TotalPhysicalMemory / 1GB, 2))) GiB")
$lineas.Add("sistema: $($so.Caption) $($so.Version), $($so.OSArchitecture)")
$lineas.Add("Docker: $($p[0]) en $($p[1])")
$lineas.Add("máquina de Docker: kernel $($p[2]), arquitectura $($p[3]), $($p[4]) CPU y $(Texto-Real ([Math]::Round([double]$p[5] / 1GB, 2))) GiB de memoria asignados, cgroup v$($p[6]) ($($p[7]))")
$imagenes = @{}
foreach ($k in Contenedores $Proyecto) {
    $s = $k.Config.Labels.'com.docker.compose.service'
    $img = docker image inspect $k.Image | Desde-Json
    Exigir-Exito "docker image inspect de $s"
    $imagenes[$s] = "$($img.Os)/$($img.Architecture)"
}
foreach ($s in @($imagenes.Keys | Sort-Object)) { $lineas.Add("imagen de ${s}: $($imagenes[$s])") }
$lineas | Set-Content -LiteralPath $ruta -Encoding UTF8
"Datos de la estación en $ruta"
