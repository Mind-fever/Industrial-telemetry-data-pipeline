"""Reparte las muestras de un perfil de CPU del núcleo en los grupos de docs/v2/004. No necesita Docker: usa 'go tool pprof'.

    python perfil.py resultados-004/<corrida>/nucleo.pb.gz
"""

from __future__ import annotations

import re
import subprocess
import sys
from collections import Counter
from pathlib import Path

GRUPOS = ("recolector", "planificador", "http", "json_y_transformacion", "nats", "metricas_y_log", "otros")

# En el binario del núcleo el paquete se llama main; en sus pruebas, con la ruta entera.
PROPIO = r"^(?:main|github\.com/Mind-fever/Industrial-telemetry-data-pipeline/cmd/nucleo)\."
MODULO = r"^github\.com/Mind-fever/Industrial-telemetry-data-pipeline/internal/"

RECOLECTOR = re.compile(r"^runtime\.(gc[A-Z]|bgsweep|bgscavenge|sweepone|scanobject|scanblock|scanSpan|scanObjectsSmall|markroot|greyobject|wbBufFlush|\(\*gc|\(\*wbBuf\)|"
                        r"\(\*sweepLocked\)|\(\*mspan\)\.sweep|\(\*scavenge|\(\*pageAlloc\)\.scavenge|deductSweepCredit|_GC\b)")
METRICAS = re.compile(rf"{MODULO}metricas\.|{PROPIO}muestraDeContadores|^log\.")
JSON_PROPIO = re.compile(rf"{PROPIO}(decodificar|\(?mapeos\)?\.)|{MODULO}evento\.")
PUBLICAR = re.compile(rf"{PROPIO}\(\*publicadorJetStream\)")
NATS = re.compile(r"^github\.com/nats-io/")
HTTP = re.compile(rf"^net/http\.|{PROPIO}\(\*servidor\)")
# El tiempo de ejecución de Go trabajando para sí mismo: elegir qué goroutine sigue, dormir y despertar hilos, mirar la red.
PLANIFICADOR = re.compile(r"^runtime\.(mcall|schedule|findRunnable|park_m|mstart|mstart0|mstart1|sysmon|goexit0|gosched_m|gopreempt_m|_System|morestack|netpoll|bgMark|forcegchelper)\b")
SISTEMA = re.compile(r"(^|\.)(Raw)?Syscall(6|N)?$|^runtime\.(futex|epollwait|epollctl|usleep|nanosleep|osyield|write1|read|madvise|tgkill|cgocall|stdcall\w*)$|\.(EpollWait|EpollCtl|Futex)$")


def grupo(pila: list[str]) -> str:
    """El grupo de una muestra. pila va de la función que estaba corriendo a la que la llamó primero."""
    # Van antes porque aparecen adentro de los otros: al pedir memoria se ayuda al recolector, y las métricas se publican con nats.go.
    if any(RECOLECTOR.search(f) for f in pila):
        return "recolector"
    if any(METRICAS.search(f) for f in pila):
        return "metricas_y_log"
    con_json = False
    for f in pila:  # decide el primer paquete que dice para qué era; runtime, syscall, net o bufio no lo dicen
        con_json = con_json or f.startswith("encoding/json")
        if JSON_PROPIO.search(f):
            return "json_y_transformacion"
        if PUBLICAR.search(f):
            return "json_y_transformacion" if con_json else "nats"
        if NATS.search(f):
            return "nats"
        if HTTP.search(f):
            return "http"
    # En una pila propia del sistema (systemstack) no queda quién llamó: es Go moviendo goroutines e hilos.
    solo_go = all(f.startswith(("runtime.", "_.", "internal/runtime/")) for f in pila)
    return "planificador" if solo_go or any(PLANIFICADOR.search(f) for f in pila) else "otros"


def leer(texto: str) -> dict:
    """La salida de 'go tool pprof -traces -unit=us': duración, total y muestras (microsegundos, pila)."""
    d = re.search(r"Duration: ([\d.]+)(ms|s|mins?|m)?, Total samples = ([\d.]+)us", texto)
    if not d:
        raise ValueError("no parece la salida de go tool pprof -traces -unit=us")
    muestras: list[tuple[float, list[str]]] = []
    for bloque in re.split(r"^-+\+-+$", texto, flags=re.M)[1:]:
        lineas = [x for x in bloque.splitlines() if x.strip()]
        pila, us = [], 0.0
        for x in lineas:
            m = re.match(r"^\s*([\d.]+)us\s+(.+)$", x)
            if m:
                us, x = float(m[1]), m[2]
            elif re.match(r"^\s*\w+:\s", x):  # una etiqueta del perfil, no una función
                continue
            pila.append(x.strip().removesuffix(" (inline)"))
        if us and pila:
            muestras.append((us, pila))
    return {"segundos": float(d[1]) * {"ms": 0.001, "m": 60, "min": 60, "mins": 60}.get(d[2], 1), "total_us": float(d[3]), "muestras": muestras}


def resumir(p: dict) -> dict:
    """Núcleos de CPU por grupo, llamadas al sistema por grupo y funciones propias (con todo lo que llamaron)."""
    grupos, sistema, propias, hojas = Counter(), Counter(), Counter(), Counter()
    for us, pila in p["muestras"]:
        g = grupo(pila)
        grupos[g] += us
        hojas[pila[0]] += us
        if any(SISTEMA.search(f) for f in pila[:3]):
            sistema[g] += us
        for f in {f for f in pila if re.search(f"{PROPIO}|{MODULO}", f)}:
            propias[re.sub(PROPIO, "main.", f)] += us
    suma = sum(grupos.values())
    if abs(suma - p["total_us"]) > 0.01 * p["total_us"]:
        raise ValueError(f"las muestras suman {suma} us y el perfil dice {p['total_us']}")
    nucleos = lambda us: round(us / 1e6 / p["segundos"], 5)
    parte = lambda us: round(us / suma, 4) if suma else 0.0
    return {"segundos": p["segundos"], "cpu_nucleos": nucleos(suma),
            "grupos": {g: {"nucleos": nucleos(grupos[g]), "parte": parte(grupos[g]), "en_el_sistema": parte(sistema[g])} for g in GRUPOS},
            "propias": {f: parte(us) for f, us in propias.most_common(15)}, "funciones": {f: parte(us) for f, us in hojas.most_common(25)}}


def analizar(archivo: Path) -> dict:
    r = subprocess.run(["go", "tool", "pprof", "-traces", "-unit=us", str(archivo)], capture_output=True, text=True, encoding="utf-8", timeout=120)
    if r.returncode:
        raise RuntimeError(f"go tool pprof: {r.stderr[-500:]}")
    return resumir(leer(r.stdout))


if __name__ == "__main__":
    x = analizar(Path(sys.argv[1]))
    print(f"{x['cpu_nucleos']} núcleos durante {x['segundos']} s")
    for g, v in sorted(x["grupos"].items(), key=lambda kv: -kv[1]["parte"]):
        print(f"{v['parte']:7.1%}  {g} (en llamadas al sistema: {v['en_el_sistema']:.1%})")
    for titulo in ("propias", "funciones"):
        print(f"\n{titulo}:")
        for f, parte in x[titulo].items():
            print(f"{parte:7.1%}  {f}")
