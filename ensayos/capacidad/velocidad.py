"""Si la CPU de dos grupos de corridas se puede comparar: solo si la máquina anduvo parecido. La regla está en docs/v2/metodo.md. Solo lee lo guardado.

    python velocidad.py --servicio nucleo --unas corte-100ms --otras corte-20ms

--unas y --otras son el nombre de las corridas hasta el -r1, -r2 o -r3. El servicio tiene que hacer el mismo trabajo por evento en las dos.

Docker no dice en qué núcleo del procesador corre cada cosa ni a qué velocidad. Se ve por lo que le cuesta un evento a un servicio que hace siempre lo mismo.
"""

from __future__ import annotations

import argparse
import csv
import json
import statistics
from pathlib import Path

import reglas_004 as r4

AQUI = Path(__file__).parent
DESDE = 20        # s: antes, las corridas están arrancando
ADENTRO = 1.25    # entre los tramos lentos y los rápidos de una corrida
ENTRE = 0.05      # entre la corrida más barata y la más cara, de los dos grupos
MINIMO = 2        # corridas que tienen que quedar de cada lado


def costo_por_tramo(carpeta: Path, servicio: str) -> list[float]:
    """µs de CPU por evento entre cada lectura del cgroup y la siguiente, hasta el corte si lo hubo."""
    r = json.loads((carpeta / "resumen.json").read_text(encoding="utf-8"))
    with (carpeta / "cgroup.csv").open(encoding="utf-8") as f:
        xs = [(float(x["segundo"]), float(x["uptime"]), int(x["cpu_ns"])) for x in csv.DictReader(f) if x["contenedor"] == servicio]
    hasta = r.get("corte_desde_s") or r["segundos"]
    return [(b[2] - a[2]) / 1000 / (b[1] - a[1]) / r["carga"] for a, b in zip(xs, xs[1:]) if a[0] >= DESDE and b[0] <= hasta]


def cambio_adentro(costos: list[float]) -> float:
    """Cuántas veces más que los rápidos cuestan los tramos lentos, sin contar el 10 % de cada punta. Con menos de 10 tramos cuentan todos."""
    v = sorted(costos)
    return v[min(len(v) - 1, int(0.9 * len(v)))] / v[int(0.1 * len(v))]


def comparar(unas: list[Path], otras: list[Path], servicio: str) -> dict:
    """Qué corridas quedan afuera y por qué, y si con las demás se puede comparar."""
    leer = lambda c: json.loads((c / "resumen.json").read_text(encoding="utf-8"))
    cargas = {leer(c)["carga"] for c in [*unas, *otras]}
    if len(cargas) != 1:
        return {"se_puede": False, "motivo": "las cargas son distintas: ningún servicio hace el mismo trabajo por evento", "afuera": {}}
    afuera, medianas = {}, []
    for grupo in (unas, otras):
        quedan = []
        for c in grupo:
            x, costos = leer(c)["contenedores"][servicio], costo_por_tramo(c, servicio)
            if x["cpu_nucleos"] >= r4.CUOTA_LLENA * x["limite_cpu"]:
                # Con la cuota llena, la CPU por evento es la cuota dividida por la carga: da siempre igual, ande como ande la máquina.
                afuera[c.name] = f"{servicio} llenó su cuota"
            elif (v := cambio_adentro(costos)) > ADENTRO:
                afuera[c.name] = f"cambió {v:.2f} veces adentro de la corrida"
            else:
                quedan.append(statistics.median(costos))
        medianas.append(quedan)
    if min(map(len, medianas)) < MINIMO:
        return {"se_puede": False, "motivo": f"quedan menos de {MINIMO} corridas de un lado", "afuera": afuera}
    # Todas contra todas: dos grupos con el mismo promedio pueden tener adentro corridas muy distintas.
    todas = medianas[0] + medianas[1]
    de_mas = max(todas) / min(todas) - 1
    textos = [", ".join(f"{x:.0f}" for x in m) for m in medianas]
    return {"se_puede": de_mas <= ENTRE, "motivo": f"{servicio}: {textos[0]} contra {textos[1]} µs por evento. De la más barata a la más cara, {100 * de_mas:.1f} %", "afuera": afuera}


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    for x in ("--servicio", "--unas", "--otras"):
        p.add_argument(x, required=True)
    p.add_argument("--carpeta", type=Path, default=AQUI / "resultados-004")
    a = p.parse_args()
    grupos = [sorted(d for d in a.carpeta.glob(f"{x}-r*") if (d / "resumen.json").exists()) for x in (a.unas, a.otras)]
    if not all(grupos):
        raise SystemExit("no hay corridas con ese nombre")
    print(json.dumps(comparar(*grupos, a.servicio), ensure_ascii=False, indent=1))


if __name__ == "__main__":
    main()
