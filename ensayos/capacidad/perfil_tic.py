"""Por qué los perfiles del núcleo están incompletos: la prueba de docs/v2/004 (resultados.md, "Por qué falta casi la mitad").

    python perfil_tic.py             las 12 corridas de 60 s, y al final la conclusión. Si se corta, el mismo comando sigue
    python perfil_tic.py --resumen   solo la tabla y la conclusión, desde lo guardado

Un programa chico (cmd/prueba-perfil) gasta CPU sin parar o de a ratos cortos, en un contenedor sin el middleware, y se perfila a 100 y a
20 muestras por segundo. Cada corrida queda en resultados-004/perfil-tic/ con su perfil. Los criterios se escribieron antes de correrla.
"""

from __future__ import annotations

import argparse
import base64
import json
import re
import subprocess
from datetime import datetime
from pathlib import Path

import cola
import ensayo
import perfil

RESULTADOS = ensayo.AQUI / "resultados-004" / "perfil-tic"
IMAGEN = f"{ensayo.PROYECTO}-prueba-perfil"
FORMAS = {"seguido": "sin parar", "ratos": "de a ratos"}
COMBINACIONES = [("seguido", 100), ("ratos", 100), ("ratos", 20), ("seguido", 20)]
CORRIDAS, SEGUNDOS = 3, 60


def construir() -> None:
    subprocess.run(["docker", "build", "-t", IMAGEN, "--build-arg", "COMPONENTE=prueba-perfil", str(ensayo.REPO)], check=True)


def correr(forma: str, por_seg: int) -> dict:
    """Una corrida en un contenedor nuevo, sin límite de CPU: acá no se mira qué pasa cuando la cuota frena."""
    subprocess.run(["docker", "rm", "-f", IMAGEN], capture_output=True, timeout=60)
    try:
        salida = ensayo.docker("run", "--rm", "--name", IMAGEN, "-e", f"FORMA={forma}", "-e", f"POR_SEG={por_seg}", "-e", f"SEGUNDOS={SEGUNDOS}", IMAGEN, plazo=SEGUNDOS + 60)
    finally:
        subprocess.run(["docker", "rm", "-f", IMAGEN], capture_output=True, timeout=60)
    return json.loads(salida)


def periodo_ns(archivo: Path) -> int:
    """Cada cuánto muestreó de verdad, según el propio perfil."""
    r = subprocess.run(["go", "tool", "pprof", "-raw", str(archivo)], capture_output=True, text=True, encoding="utf-8", timeout=120)
    m = re.search(r"^Period: (\d+)", r.stdout, re.M)
    if r.returncode or not m:
        raise RuntimeError(f"go tool pprof: {r.stderr[-300:] or 'el perfil no dice su período'}")
    return int(m[1])


def guardar(raiz: Path, nombre: str, x: dict) -> dict:
    archivo = raiz / f"{nombre}.pb.gz"
    archivo.write_bytes(base64.b64decode(x.pop("perfil")))
    if periodo_ns(archivo) != 10**9 // x["por_segundo"]:
        raise RuntimeError(f"{nombre}: el perfil no muestreó a {x['por_segundo']} por segundo")
    p = perfil.analizar(archivo)
    cpu_s = x["cpu_cgroup_ns"] / 1e9
    x |= {"cpu_cgroup_nucleos": round(cpu_s / x["segundos"], 4), "cpu_perfil_s": round(p["cpu_nucleos"] * p["segundos"], 3)}
    x["cobertura_pct"] = round(100 * x["cpu_perfil_s"] / cpu_s, 1)
    x["terminado"] = datetime.now().isoformat(timespec="seconds")
    # Al final: si el .json está, la corrida está completa.
    (raiz / f"{nombre}.json").write_text(json.dumps(x, ensure_ascii=False, indent=1), encoding="utf-8")
    return x


def medir(raiz: Path, hacer=correr, ajenos=ensayo.ajenos, enchufada=cola.energia, preparar=construir) -> None:
    raiz.mkdir(parents=True, exist_ok=True)
    # Intercaladas, para que un cambio en la PC no caiga en una sola combinación.
    faltan = [(f, h, n) for n in range(1, CORRIDAS + 1) for f, h in COMBINACIONES if not (raiz / f"{f}-{h}-r{n}.json").exists()]
    if not faltan:
        return
    condiciones(ajenos, enchufada)
    preparar()
    for i, (f, h, n) in enumerate(faltan, 1):
        condiciones(ajenos, enchufada)
        x = guardar(raiz, f"{f}-{h}-r{n}", hacer(f, h))
        print(f"{datetime.now():%H:%M:%S} {i} de {len(faltan)}: {FORMAS[f]} a {h}, corrida {n}: {x['cobertura_pct']} %", flush=True)


def condiciones(ajenos, enchufada) -> None:
    if otros := ajenos():
        raise SystemExit(f"hay otros contenedores en marcha: {', '.join(otros)}. No los detengo. Lo ya medido quedó guardado.")
    if enchufada() != "Online":
        raise SystemExit("la PC no está enchufada. Lo ya medido quedó guardado.")


def leer(raiz: Path) -> dict[tuple[str, int], list[dict]]:
    return {(f, h): [json.loads(a.read_text(encoding="utf-8")) for n in range(1, CORRIDAS + 1) if (a := raiz / f"{f}-{h}-r{n}.json").exists()] for f, h in COMBINACIONES}


def concluir(c: dict[tuple[str, int], list[float]]) -> str:
    """Los criterios de resultados.md. Cada uno se exige en las 3 corridas; si no se cumple ninguno entero, no se concluye."""
    todas = lambda clave, cumple: all(cumple(x) for x in c[clave])
    if any(len(x) < CORRIDAS for x in c.values()):
        return "Faltan corridas: todavía no se concluye."
    seguido, ratos, lento = ("seguido", 100), ("ratos", 100), ("ratos", 20)
    # Primero, si la medida sirve. Lo demás supone que sin parar se registra casi todo.
    if todas(seguido, lambda x: x < 90):
        return "El problema es otro, del perfil o del cgroup: sin parar a 100 tampoco llega al 90 %."
    if not todas(seguido, lambda x: x >= 90):
        return "No se concluye: sin parar a 100, las corridas no coinciden."
    if todas(ratos, lambda x: x >= 90):
        return "Causa descartada: de a ratos a 100 también registra el 90 % o más."
    if todas(ratos, lambda x: 55 <= x <= 75) and todas(lento, lambda x: x >= 90):
        return "Causa confirmada: es el tic del kernel. El núcleo se podría perfilar a 20 por segundo."
    if todas(lento, lambda x: x < 90):
        return "El tic no alcanza como explicación: de a ratos a 20 tampoco llega al 90 %."
    return "No se concluye: los resultados no entran en ninguno de los criterios escritos antes."


def resumen(raiz: Path) -> str:
    datos = leer(raiz)
    filas = ["| Forma | Muestras por segundo | CPU según el cgroup, núcleos | Parte que registró el perfil |", "|---|---|---|---|"]
    num = lambda x: str(x).replace(".", ",")
    for (f, h), rs in datos.items():
        filas.append(f"| {FORMAS[f]} | {h} | {' / '.join(num(r['cpu_cgroup_nucleos']) for r in rs)} | {' / '.join(num(r['cobertura_pct']) + ' %' for r in rs)} |")
    kernel = sorted({x for rs in datos.values() for r in rs for x in r["kernel"]})
    return "\n".join([*filas, "", f"Kernel que corre: {', '.join(kernel) or 'sin dato'}.", "", concluir({k: [r["cobertura_pct"] for r in rs] for k, rs in datos.items()})])


def main(argv: list[str] | None = None, raiz: Path = RESULTADOS) -> None:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--resumen", action="store_true")
    if not p.parse_args(argv).resumen:
        medir(raiz)
    texto = resumen(raiz)
    print("\n" + texto)
    if raiz.exists():
        (raiz / "resumen.md").write_text(texto + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
