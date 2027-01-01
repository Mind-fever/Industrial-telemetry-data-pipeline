"""perf, el perfil del propio Linux, para mirar por dentro un proceso de Go desde otro contenedor. Lo usan docs/v2/004 (el núcleo) y 005 (NATS).

Anota en qué función está el proceso cada 4,7 ms de CPU, y quién llamó a quién. No usa el tic del kernel, que es lo que le hacía perder muestras
al perfil de Go en esta PC, ni los contadores del procesador. Todo queda con la hora del mismo reloj que usa el lector de cgroups (uptime), así que se
puede saber cuánto registró en cada tramo.

El contenedor de perf tiene permisos de administrador sobre el kernel de Docker. Mira, no cambia nada del que mide.
"""

from __future__ import annotations

import bisect
import gzip
import json
import re
import statistics
import subprocess
import threading
import time
from collections import Counter
from pathlib import Path
from typing import Callable, Iterable, NamedTuple

import ensayo
import perfil

IMAGEN = f"{ensayo.PROYECTO}-perf"          # también es el nombre del contenedor
TESTIGO = f"{ensayo.PROYECTO}-testigo"
CADA_NS = 4_700_000                         # no 5 ms: la cuota se repone cada 100 y el tic es cada 10, y miraría siempre los mismos momentos
MINIMO, MAXIMO = 90, 110                    # % de la CPU del cgroup: la regla de la 004
SIN_CLASIFICAR = 5                          # %, lo que se admite sin nombre o sin pila. Se fijó antes de medir (resultados.md)
KERNEL = 1 << 63                            # las direcciones de la mitad de arriba son del kernel

# Donde termina la pila de Go: la goroutine entera, o el hilo cuando Go trabaja para sí mismo.
RAICES = {"runtime.goexit", "runtime.mcall", "runtime.mstart", "runtime.mstart0", "runtime.rt0_go", "runtime.morestack"}


class Muestra(NamedTuple):
    hora: float             # uptime, en segundos
    ns: int                 # CPU que representa
    pila: tuple[str, ...]   # solo funciones del programa, de la que corría a la primera. "?" es una sin nombre
    en_kernel: bool         # si en ese momento corría el kernel en su nombre


# --- Leer lo que escribe perf --------------------------------------------------------------------------------

CABECERA = re.compile(r"^\s*(?:\d+\s+)?(\d+\.\d+):\s+(\d+)\s*$")
CUADRO = re.compile(r"^\s+([0-9a-f]+) (.+)$")


def leer(lineas: Iterable[str]) -> list[Muestra]:
    """La salida de 'perf script -F tid,time,period,ip,sym,dso'. Una línea que no se entiende es un error: no se adivina."""
    out: list[Muestra] = []
    hora, ns, pila, kernel = None, 0, [], False

    def cerrar() -> None:
        if hora is not None:
            out.append(Muestra(hora, ns, tuple(pila), kernel))

    for linea in lineas:
        linea = linea.rstrip("\r\n")
        if not linea.strip() or linea.startswith("#"):
            continue
        if m := CABECERA.match(linea):
            cerrar()
            hora, ns, pila, kernel = float(m[1]), int(m[2]), [], False
        elif (m := CUADRO.match(linea)) and hora is not None:
            if int(m[1], 16) >= KERNEL:
                # Los cuadros van de adentro hacia afuera: si hay del kernel, son los primeros.
                kernel = True
                continue
            nombre = m[2].removesuffix(" (inlined)")
            # El archivo va al final, entre paréntesis. Las funciones de Go también los llevan: se corta el último.
            nombre = nombre.rpartition(" (")[0] or nombre
            pila.append("?" if nombre == "[unknown]" else nombre.removesuffix(".abi0"))
        else:
            raise ValueError(f"no se entiende esta línea de perf: {linea[:200]!r}")
    cerrar()
    return sorted(out, key=lambda m: m.hora)


def guardar(muestras: list[Muestra], archivo: Path) -> None:
    """Cada pila distinta se escribe una sola vez: de decenas de MB a uno, sin perder nada de lo que se usa."""
    pilas: dict[tuple, int] = {}
    filas = [[m.hora, m.ns, pilas.setdefault(m.pila, len(pilas)), int(m.en_kernel)] for m in muestras]
    with gzip.open(archivo, "wt", encoding="utf-8") as f:
        json.dump({"pilas": list(pilas), "muestras": filas}, f, separators=(",", ":"))


def abrir(archivo: Path) -> list[Muestra]:
    with gzip.open(archivo, "rt", encoding="utf-8") as f:
        x = json.load(f)
    pilas = [tuple(p) for p in x["pilas"]]
    return [Muestra(h, ns, pilas[i], bool(k)) for h, ns, i, k in x["muestras"]]


# --- Si se le puede creer ------------------------------------------------------------------------------------

def limpia(pila: tuple[str, ...]) -> tuple[str, ...]:
    """Cuando una goroutine espera, Go pasa a elegir cuál sigue (mcall), y perf sigue leyendo quién esperaba. Ese trabajo es de Go, no de quien esperó."""
    return pila[:pila.index("runtime.mcall") + 1] if "runtime.mcall" in pila else pila


def es_de_go(f: str) -> bool:
    return f == "?" or f.startswith(("runtime.", "_.", "internal/runtime/"))


def problema(pila: tuple[str, ...], marca: Callable[[tuple], bool]) -> str | None:
    """Por qué no se sabe de quién es una muestra. marca dice si alguna función de la pila ya alcanza para saberlo, aunque esté cortada."""
    if all(f == "?" for f in pila):
        return "sin nombre"
    if pila[-1] in RAICES or marca(pila):
        return None
    return "sin pila"


def en_la_ventana(muestras: list[Muestra], desde: float, hasta: float) -> list[Muestra]:
    """muestras va en orden de hora, como las deja leer."""
    hora = lambda m: m.hora
    return muestras[bisect.bisect_left(muestras, desde, key=hora):bisect.bisect_left(muestras, hasta, key=hora)]


def cobertura_por_tramo(muestras: list[Muestra], lecturas: list[tuple[float, int]]) -> list[dict]:
    """lecturas: (uptime, cpu_ns) del cgroup. Solo los tramos que perf grabó enteros."""
    if not muestras:
        return []
    horas = [m.hora for m in muestras]
    desde, hasta = min(horas), max(horas)
    out = []
    for (a, x), (b, y) in zip(lecturas, lecturas[1:]):
        if a >= desde and b <= hasta and y > x:
            ns = sum(m.ns for m in en_la_ventana(muestras, a, b))
            out.append({"desde": a, "hasta": b, "perf_ns": ns, "cgroup_ns": y - x, "pct": round(100 * ns / (y - x), 1)})
    return out


def cobertura(tramos: list[dict]) -> float | None:
    """La de todos los tramos juntos, en %."""
    return round(100 * sum(t["perf_ns"] for t in tramos) / sum(t["cgroup_ns"] for t in tramos), 1) if tramos else None


# --- En qué gasta el núcleo ----------------------------------------------------------------------------------

GRUPOS = (*perfil.GRUPOS, "sin_clasificar")


def marca_del_nucleo(pila: tuple[str, ...]) -> bool:
    return perfil.grupo(list(pila)) not in ("planificador", "otros")


def repartir(muestras: list[Muestra]) -> dict:
    """La CPU por grupo, con los mismos grupos de la 004, y aparte lo que no se sabe de quién es."""
    total = sum(m.ns for m in muestras)
    grupos, kernel, propias, sin = Counter(), Counter(), Counter(), Counter()
    cortadas = 0
    for m in muestras:
        pila = limpia(m.pila)
        p = problema(pila, marca_del_nucleo)
        g = "sin_clasificar" if p else perfil.grupo(list(pila))
        grupos[g] += m.ns
        sin[p] += m.ns
        cortadas += m.ns * (not pila or pila[-1] not in RAICES)
        kernel[g] += m.ns * m.en_kernel
        for f in {re.sub(perfil.PROPIO, "main.", f) for f in pila if re.search(f"{perfil.PROPIO}|{perfil.MODULO}", f)}:
            propias[f] += m.ns
    pct = lambda ns: round(100 * ns / total, 2) if total else 0.0
    return {"muestras": len(muestras), "grupos": {g: {"parte": round(grupos[g] / total, 4) if total else 0.0, "en_el_sistema": round(kernel[g] / total, 4) if total else 0.0} for g in GRUPOS},
            "sin_nombre_pct": pct(sin["sin nombre"]), "sin_pila_pct": pct(sin["sin pila"]), "sin_clasificar_pct": pct(sin["sin nombre"] + sin["sin pila"]),
            # Las cortadas que igual se clasifican: se informan, porque podrían tener más arriba algo que no se ve.
            "pilas_cortadas_pct": pct(cortadas), "propias": {f: round(ns / total, 4) for f, ns in propias.most_common(15)}}


# --- Grabar --------------------------------------------------------------------------------------------------

def construir() -> None:
    subprocess.run(["docker", "build", "-t", IMAGEN, "-"], input=f"FROM {ensayo.ALPINE}\nRUN apk add --no-cache perf=7.1.5-r0\n".encode(), check=True, capture_output=True, timeout=300)


def orden(contenedor: str, segundos: int) -> list[str]:
    """El proceso que se mira es el 1 de su contenedor. perf lee los nombres de sus funciones de su propio ejecutable."""
    programa = (f"echo \"# inicio_proceso $(cut -d' ' -f22 /proc/1/stat)\"; "
                f"perf record -q -k CLOCK_BOOTTIME -e cpu-clock -c {CADA_NS} --call-graph fp -p 1 -o /tmp/p.data -- sleep {segundos} >&2 && "
                "perf script -i /tmp/p.data --no-inline -F tid,time,period,ip,sym,dso && echo '# fin'")
    return ["docker", "run", "--rm", "--name", IMAGEN, "--network", "none", "--pid", f"container:{contenedor}", "--cap-add", "SYS_ADMIN", "--cap-add", "SYS_PTRACE",
            "--security-opt", "seccomp=unconfined", IMAGEN, "sh", "-c", programa]


class Grabacion:
    """perf corriendo durante un rato. El texto entero queda en disco hasta que se pudo leer: si el lector falla, lo medido no se pierde."""

    def __init__(self, contenedor: str, carpeta: Path, segundos: int, lanzar=subprocess.Popen):
        self.carpeta, self.segundos = carpeta, segundos
        self.texto = carpeta / "perf.txt"
        with self.texto.open("wb") as f, (carpeta / "perf-avisos.txt").open("wb") as e:
            self.p = lanzar(orden(contenedor, segundos), stdout=f, stderr=e)
        self.fin = time.monotonic() + segundos

    def cerrar(self) -> dict:
        """Espera a que termine de escribir y guarda perf.json.gz. Devuelve lo que hace falta para ubicar las muestras."""
        codigo = self.p.wait(timeout=max(0, self.fin - time.monotonic()) + 300)
        return terminar(self.carpeta, codigo)

    def soltar(self) -> None:
        subprocess.run(["docker", "rm", "-f", IMAGEN], capture_output=True, timeout=60)


def terminar(carpeta: Path, codigo: int = 0) -> dict:
    texto = carpeta / "perf.txt"
    with texto.open(encoding="utf-8", errors="replace") as f:
        lineas = f.readlines()
    if codigo or not lineas or lineas[-1].strip() != "# fin":
        avisos = (carpeta / "perf-avisos.txt").read_text(encoding="utf-8", errors="replace")
        raise RuntimeError(f"perf no terminó bien (código {codigo}): {avisos[-300:].strip() or 'sin aviso'}")
    # Un pedazo de lo que escribió, tal cual, para poder revisar al lector.
    (carpeta / "perf-muestra.txt").write_text("".join(lineas[:400]), encoding="utf-8")
    inicio = re.match(r"# inicio_proceso (\d+)", lineas[0])
    muestras = leer(lineas)
    if not muestras or not inicio:
        raise RuntimeError("perf no dejó muestras, o falta cuándo arrancó el proceso")
    guardar(muestras, carpeta / "perf.json.gz")
    texto.unlink()  # lo escribió esta grabación y ya está guardado, sin lo repetido
    # Linux anota el arranque de cada proceso en centésimas desde que arrancó la máquina.
    return {"muestras": len(muestras), "desde": min(m.hora for m in muestras), "hasta": max(m.hora for m in muestras), "proceso_desde": int(inicio[1]) / 100}


# --- Lo que acompaña a una corrida ---------------------------------------------------------------------------

class AlLado:
    """Lo que se mira además de lo de siempre: perf, el testigo de velocidad y cosas que se hacen en un segundo dado. ensayo.correr lo crea y lo cierra.

    mirar: (servicio, segundo en que empieza, segundos). acciones: [(segundo, función)]."""

    def __init__(self, carpeta: Path, t0: float, segundos: int, mirar: tuple[str, int, int] | None = None, testigo: bool = False,
                 acciones: Iterable[tuple[float, Callable[[], None]]] = (), registro_de: str | None = None, grabar=Grabacion):
        self.carpeta, self.t0, self.registro_de, self.errores = carpeta, t0, registro_de, []
        self.grabacion, self.testigo, self.hechas = None, testigo, []
        if testigo:
            subprocess.run(["docker", "rm", "-f", TESTIGO], capture_output=True, timeout=60)
            ensayo.docker("run", "-d", "--name", TESTIGO, "--network", "none", TESTIGO)
        agenda = [(s, getattr(f, "__name__", "acción"), f) for s, f in acciones]
        if mirar:
            servicio, desde, dura = mirar

            def perf() -> None:
                self.grabacion = grabar(f"{ensayo.PROYECTO}-{servicio}-1", carpeta, dura)
            agenda.append((desde, "perf", perf))
        self.parar = threading.Event()
        self.hilo = threading.Thread(target=self._agenda, args=(sorted(agenda, key=lambda x: x[0]),), daemon=True)
        self.hilo.start()

    def _agenda(self, agenda: list) -> None:
        for segundo, nombre, f in agenda:
            if self.parar.wait(max(0, self.t0 + segundo - time.time())):
                return
            try:
                f()
                self.hechas.append([nombre, round(time.time() - self.t0, 1)])
            except Exception as e:
                self.errores.append(f"{nombre}: {e}")

    def cerrar(self) -> dict:
        """Con el sistema todavía levantado. Lo que falta es un error: la corrida no vale."""
        self.hilo.join(timeout=60)
        r = {"acciones": self.hechas}
        if self.testigo:
            (self.carpeta / "testigo.jsonl").write_text(ensayo.docker("logs", TESTIGO), encoding="utf-8")
        if self.registro_de:
            p = subprocess.run(["docker", "logs", "-t", f"{ensayo.PROYECTO}-{self.registro_de}-1"], capture_output=True, timeout=120)
            with gzip.open(self.carpeta / f"{self.registro_de}-entero.log.gz", "wb") as f:
                f.write(p.stdout + p.stderr)
        if self.grabacion:
            r["perf"] = self.grabacion.cerrar()
        if self.errores or self.hilo.is_alive():
            raise RuntimeError("; ".join(self.errores) or "no terminó a tiempo")
        return r

    def soltar(self) -> None:
        self.parar.set()
        subprocess.run(["docker", "rm", "-f", TESTIGO, IMAGEN], capture_output=True, timeout=60)


# --- El testigo de velocidad ---------------------------------------------------------------------------------

TESTIGO_GASTA = 0.02                        # núcleos. Más que eso ya no es un testigo
TESTIGO_MEDIDAS = 10                        # las que tiene que haber en un tramo de 5 s, de unas 25


def leer_testigo(carpeta: Path) -> list[dict]:
    return [json.loads(x) for x in (carpeta / "testigo.jsonl").read_text(encoding="utf-8").splitlines() if x.startswith("{")]


def testigo_en(lineas: list[dict], desde: float, hasta: float) -> float | None:
    """Mediana de lo que tardó la misma cuenta, en µs. Cada línea cubre el segundo anterior a su hora."""
    us = [u for x in lineas if desde + 0.8 <= x["uptime"] <= hasta for u in x["us"]]
    return statistics.median(us) if len(us) >= TESTIGO_MEDIDAS else None


def gasto_del_testigo(lineas: list[dict]) -> float | None:
    if len(lineas) < 2:
        return None
    a, b = lineas[0], lineas[-1]
    return round((b["cpu_ns"] - a["cpu_ns"]) / 1e9 / (b["uptime"] - a["uptime"]), 4)
