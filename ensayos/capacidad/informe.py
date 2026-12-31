"""Tablas (tablas.md) y figura (figura.png y figura-en.png) desde resultados/. Solo lee lo guardado: no mide ni decide nada.

    python informe.py [carpeta]
"""

from __future__ import annotations

import csv
import json
import statistics
import sys
from pathlib import Path

import reglas

AQUI = Path(__file__).resolve().parent
TRAMOS = [("lectura_a_cola", "Lectura a cola", "#257de0"), ("cola_a_cierre", "Espera en la cola y del lote", "#f47230"), ("cierre_a_204", "Escritura", "#00b894")]
TINTA, TINTA_2, LINEA, VIOLETA, ROJO = "#191919", "#666666", "#e4e4e4", "#6a4ce2", "#c92a2a"
TANDAS = ("a1", "a1-causa", "a2", "a3", "b1", "b1-20ms", "b2")
REPARTOS = {"a1": "Límites de la tesis", "a2": "Núcleo con el doble de CPU"}


def tabla(cabecera: list[str], filas: list[list]) -> str:
    texto = lambda x: "-" if x is None else str(x).replace(".", ",") if isinstance(x, float) else str(x)
    return "\n".join("| " + " | ".join(texto(c) for c in f) + " |" for f in [cabecera, ["---"] * len(cabecera), *filas]) + "\n"


def todas(r: dict) -> dict:
    """La latencia de la corrida completa: 'todas', o la única fuente."""
    lat = r.get("latencia") or {}
    return lat.get("todas") or next(iter(lat.values()), {})


def rango(valores: list) -> str:
    """'116', o '115 a 117'. Los promedios de varias corridas esconderían la diferencia entre ellas."""
    a, b = (str(x).replace(".", ",") for x in (min(valores), max(valores)))
    return a if a == b else f"{a} a {b}"


def nats_pct(r: dict) -> float:
    c = r["contenedores"]["nats"]
    return round(100 * c["rss_max_mib"] / c["limite_mib"], 1)


def por_escalon(rs: list[dict], tandas: dict[str, dict]) -> list[dict]:
    """Las corridas de capacidad agrupadas por reparto y escalón, sin las que no valen. Un escalón está confirmado solo si lo dice su tanda."""
    grupos: dict[tuple[str, int], list[dict]] = {}
    for r in rs:
        tanda = r["nombre"].split("-")[0]
        if r["tipo"] == "capacidad" and tanda in REPARTOS and r["estado"] != "no vale":
            grupos.setdefault((tanda, r["carga"]), []).append(r)
    return [{"tanda": t, "carga": c, "corridas": g, "confirmado": tandas.get(t, {}).get("confirmado") == c} for (t, c), g in sorted(grupos.items())]


def esperas_60(rs: list[dict]) -> dict[int, list[dict]]:
    """A 60 ev/s con los adaptadores, las corridas de las esperas que se midieron 3 veces."""
    grupos: dict[int, list[dict]] = {}
    for r in rs:
        if r["nombre"].startswith("b1-adaptadores-") and r["estado"] != "no vale":
            grupos.setdefault(r["espera_ms"], []).append(r)
    return {e: g for e, g in sorted(grupos.items(), reverse=True) if len(g) >= 3}


def tablas(rs: list[dict], tandas: dict[str, dict]) -> str:
    out = ["# Tablas de los ensayos\n", "Generadas por `informe.py`. Incluyen las corridas que fallaron y las que no valen.\n"]
    capacidad = [r for r in rs if r["tipo"] == "capacidad"]
    escalones = por_escalon(rs, tandas)
    if escalones:
        out += ["## Resumen por escalón\n", "Confirmado: 3 de 3 corridas, una de 15 min. Los demás escalones no se informan como capacidad.\n", tabla(
            ["Reparto", "ev/s", "Corridas", "Sostenidas", "Minutos", "Media (ms)", "p95 (ms)", "NATS, máx. (% de su límite)", "Confirmado"],
            [[REPARTOS[e["tanda"]], e["carga"], len(e["corridas"]), sum(r["estado"] == "sostiene" for r in e["corridas"]), " + ".join(str(r["segundos"] // 60) for r in e["corridas"]),
              rango([todas(r)["total"]["media"] for r in e["corridas"]]), rango([todas(r)["total"]["p95"] for r in e["corridas"]]), rango([nats_pct(r) for r in e["corridas"]]),
              "sí" if e["confirmado"] else "no"] for e in escalones])]
    esperas = esperas_60(rs)
    if esperas:
        cpu = {e: statistics.mean(r["cpu_total"] for r in g) for e, g in esperas.items()}
        out += ["## Resumen de la espera del lote, a 60 ev/s\n", f"La diferencia de CPU es entre promedios y se compara con el tope de {reglas.TOPE_CPU} núcleos.\n".replace("0.", "0,"), tabla(
            ["Espera (ms)", "Corridas", "Sostenidas", "Media (ms)", "p95 (ms)", "CPU de los contenedores (núcleos)", "CPU, promedio", "Diferencia con 100 ms"],
            [[e, len(g), sum(r["estado"] == "sostiene" for r in g), rango([todas(r)["total"]["media"] for r in g]), rango([todas(r)["total"]["p95"] for r in g]), rango([r["cpu_total"] for r in g]), round(cpu[e], 4),
              round(cpu[e] - cpu[100], 4) if e != 100 and 100 in cpu else None] for e, g in esperas.items()])]
    if capacidad:
        out += ["## Capacidad\n", tabla(
            ["Corrida", "ev/s", "Min", "Resultado", "Faltan", "Reintentos", "Atraso (s)", "Cola, min 2", "Cola, último min", "CPU de los contenedores", "Media (ms)", "p95 (ms)", "Motivos"],
            [[r["nombre"], r["carga"], r["segundos"] // 60, r["estado"], r.get("faltan"), (r.get("generador") or {}).get("reintentos"),
              round((r.get("generador") or {}).get("atraso_max_ms", 0) / 1000, 2), r.get("cola_segundo_minuto"), r.get("cola_ultimo_minuto"), r["cpu_total"],
              *(todas(r).get("total", {}).get(k) for k in ("media", "p95")), "; ".join(r["motivos"]) or "-"] for r in capacidad])]
        out += ["## Recursos en las corridas de capacidad\n",
                "Frenado: períodos en que la cuota de CPU detuvo al contenedor. `failcnt` se informa y no decide: también sube por la caché de archivos.\n",
                tabla(["Corrida", "Contenedor", "CPU (núcleos)", "Límite", "Frenado (%)", "Memoria sin caché, máx. (MiB)", "Límite (MiB)", "failcnt"],
                      [[r["nombre"], n, c.get("cpu_nucleos"), c["limite_cpu"], round(100 * c["frenado"], 1) if "frenado" in c else None, c.get("rss_max_mib"), round(c["limite_mib"]), c.get("failcnt")]
                       for r in capacidad for n, c in r["contenedores"].items()]),
                "## La notebook\n", "Pico: una muestra de CPU total de más del 85 %, de una cada 5 s.\n",
                tabla(["Corrida", "CPU total, mayor mediana de un minuto (%)", "Frecuencia, minuto 2 (% de la nominal)", "Frecuencia, último minuto", "Picos", "Energía"],
                      [[r["nombre"], max((x for x in r["notebook"]["cpu_por_minuto"] if x is not None), default=None), r["notebook"]["frecuencia_segundo_minuto"], r["notebook"]["frecuencia_ultimo_minuto"], r.get("picos"), r.get("energia")]
                       for r in capacidad])]
    latencia = [r for r in rs if r["tipo"] == "latencia" and r.get("latencia")]
    if latencia:
        out += ["## Latencia\n", "En ms. Los percentiles son una cota superior, con pasos de 1 ms: 35 quiere decir menos de 35.\n",
                tabla(["Corrida", "Espera", "Fuente", "Media", "p50", "p95", "p99", *(f"{n}, media" for _, n, _ in TRAMOS), "Resultado"],
                      [[r["nombre"], r["espera_ms"], f, *(x["total"].get(k) for k in ("media", "p50", "p95", "p99")), *(x[t].get("media") for t, _, _ in TRAMOS), r["estado"]]
                       for r in latencia for f, x in r["latencia"].items()]),
                "## Lo que cuesta esperar menos\n",
                tabla(["Corrida", "Espera", "Escrituras por s", "Eventos por lote", "CPU de los contenedores", "InfluxDB escribió (MiB)", "NATS escribió (MiB)", "En (s)"],
                      [[r["nombre"], r["espera_ms"], r.get("escrituras_por_s"), r.get("eventos_por_lote"), r["cpu_total"],
                        *((r.get("disco") or {}).get(k) for k in ("influxdb_mib", "nats_mib", "segundos"))] for r in latencia])]
    cortes = [r for r in rs if r["tipo"] == "corte"]
    if cortes:
        out += ["## Corte de la base\n", tabla(["Corrida", "Espera", "Corte (s)", "Cola al volver", "Al día en (s)", "Faltan", "Resultado"],
                                              [[r["nombre"], r["espera_ms"], r["corte_s"], r["cola_al_volver"], r["recuperacion_s"], r.get("faltan"), r["estado"]] for r in cortes])]
    if tandas:
        out += ["## Conclusión de cada tanda\n", "`agotado` es lo que marcó la regla para elegir qué límite duplicar, no una causa probada. "
                "`a1-causa` y `a2` dejaron la causa sin identificar.\n", "```json\n" + json.dumps(tandas, ensure_ascii=False, indent=1) + "\n```\n"]
    return "\n".join(out)


TEXTOS = {
    "es": {"a": "Corridas a cada carga", "ax": "eventos por segundo", "b": "Latencia media por tramo, a 60 ev/s", "bx": "milisegundos, promedio de 3 corridas",
           "a1": "Límites de\nla tesis", "a2": "Núcleo con el\ndoble de CPU", "15": "sostuvo 15 min", "5": "sostuvo 5 min", "x": "falló", "conf": "{} confirmado: 3 de 3",
           "tramos": [n for _, n, _ in TRAMOS], "espera": "Espera de\n{} ms", "miles": ".",
           "pie": "Una notebook x86 con Docker e InfluxDB. Capacidad: carga directa al núcleo, sin adaptadores, hasta 2.400 ev/s. Latencia: con los adaptadores. La espera de 20 ms no se probó con un corte de la base."},
    "en": {"a": "Runs at each load", "ax": "events per second", "b": "Average latency by stage, at 60 events/s", "bx": "milliseconds, average of 3 runs",
           "a1": "Original\nlimits", "a2": "Core with\ntwice the CPU", "15": "held 15 min", "5": "held 5 min", "x": "failed", "conf": "{} confirmed: 3 of 3",
           "tramos": ["Reading to queue", "Waiting in queue and batch", "Write"], "espera": "{} ms\nbatch wait", "miles": ",",
           "pie": "One x86 laptop with Docker and InfluxDB. Capacity: load sent straight to the core, without the adapters, up to 2,400 events/s. Latency: with the adapters. The 20 ms wait was not tested with a database outage."},
}


def figura(rs: list[dict], tandas: dict[str, dict], destino: Path, idioma: str = "es") -> bool:
    """Dos paneles: cada corrida de capacidad con su resultado, y la latencia por tramo con las esperas medidas 3 veces.

    La capacidad va corrida por corrida y no como una barra por reparto: dos barras (1.200 y 2.400) darían a entender que la CPU duplicó
    la capacidad, y con los límites de la tesis también se sostuvieron cargas mayores, sin confirmar.
    """
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt

    escalones, esperas, t = por_escalon(rs, tandas), esperas_60(rs), TEXTOS[idioma]
    if not escalones or not esperas:
        return False
    miles = lambda n: f"{n:,}".replace(",", t["miles"])
    plt.rcParams.update({"font.family": ["Segoe UI", "DejaVu Sans"], "font.size": 10, "text.color": TINTA, "axes.labelcolor": TINTA_2, "xtick.color": TINTA_2, "ytick.color": TINTA})
    fig, (a, b) = plt.subplots(1, 2, figsize=(12, 4.6), gridspec_kw={"width_ratios": [1.25, 1]}, facecolor="white")
    for ax in (a, b):
        ax.spines[["top", "right", "left"]].set_visible(False)
        ax.spines["bottom"].set_color(LINEA)
        ax.tick_params(length=0)
        ax.xaxis.grid(True, color=LINEA, linewidth=0.8)
        ax.set_axisbelow(True)

    filas = [x for x in REPARTOS if any(e["tanda"] == x for e in escalones)]
    for e in escalones:
        y0, n = filas.index(e["tanda"]), len(e["corridas"])
        for i, r in enumerate(e["corridas"]):
            y = y0 + 0.17 * (i - (n - 1) / 2)
            if r["estado"] != "sostiene":
                a.scatter(e["carga"], y, s=75, marker="x", color=ROJO, linewidths=2.4, zorder=3)
            else:
                a.scatter(e["carga"], y, s=85, facecolor=VIOLETA if r["segundos"] >= 900 else "white", edgecolor=VIOLETA, linewidths=1.8, zorder=3)
        if e["confirmado"]:
            derecha = e["carga"] == max(reglas.ESCALONES)
            a.text(e["carga"] + (60 if derecha else 0), y0 - 0.33, t["conf"].format(miles(e["carga"])), ha="right" if derecha else "center", va="bottom", fontweight="bold")
    a.scatter([], [], s=85, facecolor=VIOLETA, edgecolor=VIOLETA, label=t["15"])
    a.scatter([], [], s=85, facecolor="white", edgecolor=VIOLETA, linewidths=1.8, label=t["5"])
    a.scatter([], [], s=75, marker="x", color=ROJO, linewidths=2.4, label=t["x"])
    a.set_yticks(range(len(filas)), [t[x] for x in filas])
    a.set_ylim(-0.6, len(filas) - 0.55)
    a.set_xticks(reglas.ESCALONES, [miles(x) for x in reglas.ESCALONES])
    a.set_xlim(500, 2500)
    a.set_title(t["a"], loc="left", fontsize=12, fontweight="bold", pad=30)
    a.set_xlabel(t["ax"])

    pos, izquierda = range(len(esperas)), [0.0] * len(esperas)
    for (tramo, _, color), nombre in zip(TRAMOS, t["tramos"]):
        valores = [statistics.mean(todas(r)[tramo]["media"] for r in g) for g in esperas.values()]
        b.barh(pos, valores, left=izquierda, height=0.42, color=color, label=nombre, edgecolor="white", linewidth=1.5)
        izquierda = [x + v for x, v in zip(izquierda, valores)]
    for p, total, g in zip(pos, izquierda, esperas.values()):
        p95 = rango([todas(r)["total"]["p95"] for r in g]).replace(" a ", "–")
        b.text(total, p - 0.07, f"  {total:.0f} ms", va="center", fontweight="bold")
        b.text(total, p + 0.13, f"  p95: {p95}", va="center", color=TINTA_2, fontsize=9)
    b.set_yticks(pos, [t["espera"].format(e) for e in esperas])
    b.set_xlim(0, 1.32 * max(izquierda))
    b.set_ylim(-0.6, len(esperas) - 0.45)
    b.set_title(t["b"], loc="left", fontsize=12, fontweight="bold", pad=30)
    b.set_xlabel(t["bx"])
    for ax in (a, b):
        ax.legend(loc="lower left", bbox_to_anchor=(-0.02, 1.0), ncols=3, frameon=False, handlelength=0.9, handleheight=0.9, handletextpad=0.5, columnspacing=1.1, borderaxespad=0.2, fontsize=9)
        ax.invert_yaxis()
    fig.text(0.01, 0.01, t["pie"], color=TINTA_2, fontsize=8.5)
    fig.tight_layout(rect=(0, 0.04, 1, 1), w_pad=3)
    fig.savefig(destino, dpi=160)
    plt.close(fig)
    return True


def leer(carpeta: Path) -> tuple[list[dict], dict[str, dict]]:
    rs = []
    for p in carpeta.glob("*/resumen.json"):
        r = json.loads(p.read_text(encoding="utf-8"))
        with (p.parent / "notebook.csv").open(encoding="utf-8") as f:
            r["picos"] = sum(float(x["cpu_total_pct"] or 0) > reglas.CPU_NOTEBOOK for x in csv.DictReader(f) if float(x["segundo"]) >= 0)
        energia = p.parent / "energia.json"
        r["energia"] = json.loads(energia.read_text(encoding="utf-8"))["energia"] if energia.exists() else None
        rs.append(r)
    rs.sort(key=lambda r: r["comienzo"])
    return rs, {t: json.loads((carpeta / f"{t}.json").read_text(encoding="utf-8")) for t in TANDAS if (carpeta / f"{t}.json").exists()}


def main() -> None:
    carpeta = Path(sys.argv[1]) if len(sys.argv) > 1 else AQUI / "resultados"
    rs, tandas = leer(carpeta)
    (carpeta / "tablas.md").write_text(tablas(rs, tandas), encoding="utf-8", newline="\n")
    print(f"{len(rs)} corridas en {carpeta / 'tablas.md'}")
    for nombre, idioma in (("figura.png", "es"), ("figura-en.png", "en")):
        print(f"{nombre} lista" if figura(rs, tandas, carpeta / nombre, idioma) else f"{nombre}: faltan las tandas de capacidad o las de latencia")


if __name__ == "__main__":
    main()
