"""Tablas (tablas.md) y figura (figura.png) desde resultados/. Solo lee lo guardado: no mide ni decide nada.

    python informe.py [carpeta]
"""

from __future__ import annotations

import json
import statistics
import sys
from pathlib import Path


AQUI = Path(__file__).resolve().parent
TRAMOS = [("lectura_a_cola", "Lectura a cola", "#257de0"), ("cola_a_cierre", "Espera en la cola y del lote", "#f47230"), ("cierre_a_204", "Escritura", "#00b894")]
TINTA, TINTA_2, LINEA = "#191919", "#666666", "#e4e4e4"
CARGAS = {"adaptadores": "60 ev/s, con adaptadores", "generador": "600 ev/s, con generador"}


def tabla(cabecera: list[str], filas: list[list]) -> str:
    texto = lambda x: "-" if x is None else str(x).replace(".", ",") if isinstance(x, float) else str(x)
    return "\n".join("| " + " | ".join(texto(c) for c in f) + " |" for f in [cabecera, ["---"] * len(cabecera), *filas]) + "\n"


def todas(r: dict) -> dict:
    """La latencia de la corrida completa: 'todas', o la única fuente."""
    lat = r.get("latencia") or {}
    return lat.get("todas") or next(iter(lat.values()), {})


def tablas(rs: list[dict], tandas: dict[str, dict]) -> str:
    out = ["# Tablas de los ensayos\n", "Generadas por `informe.py`. Incluyen las corridas que fallaron y las que no valen.\n"]
    capacidad = [r for r in rs if r["tipo"] == "capacidad"]
    if capacidad:
        out += ["## Capacidad\n", tabla(
            ["Corrida", "ev/s", "Min", "Resultado", "Faltan", "Reintentos", "Atraso (s)", "Cola, min 2", "Cola, último min", "CPU de los contenedores", "Motivos"],
            [[r["nombre"], r["carga"], r["segundos"] // 60, r["estado"], r.get("faltan"), (r.get("generador") or {}).get("reintentos"),
              round((r.get("generador") or {}).get("atraso_max_ms", 0) / 1000, 2), r.get("cola_segundo_minuto"), r.get("cola_ultimo_minuto"), r["cpu_total"],
              "; ".join(r["motivos"]) or "-"] for r in capacidad])]
        out += ["## Recursos en las corridas de capacidad\n",
                "Frenado: períodos en que la cuota de CPU detuvo al contenedor. `failcnt` se informa y no decide: también sube por la caché de archivos.\n",
                tabla(["Corrida", "Contenedor", "CPU (núcleos)", "Límite", "Frenado (%)", "Memoria sin caché, máx. (MiB)", "Límite (MiB)", "failcnt"],
                      [[r["nombre"], n, c.get("cpu_nucleos"), c["limite_cpu"], round(100 * c["frenado"], 1) if "frenado" in c else None, c.get("rss_max_mib"), round(c["limite_mib"]), c.get("failcnt")]
                       for r in capacidad for n, c in r["contenedores"].items()]),
                "## La notebook\n",
                tabla(["Corrida", "CPU total, mayor mediana de un minuto (%)", "Frecuencia, minuto 2 (% de la nominal)", "Frecuencia, último minuto"],
                      [[r["nombre"], max((x for x in r["notebook"]["cpu_por_minuto"] if x is not None), default=None), r["notebook"]["frecuencia_segundo_minuto"], r["notebook"]["frecuencia_ultimo_minuto"]]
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
                        *(r["contenedores"].get(s, {}).get("escritura_mib") for s in ("influxdb", "nats")), r["contenedores"].get("nats", {}).get("ventana_s")] for r in latencia])]
    cortes = [r for r in rs if r["tipo"] == "corte"]
    if cortes:
        out += ["## Corte de la base\n", tabla(["Corrida", "Espera", "Corte (s)", "Cola al volver", "Al día en (s)", "Faltan", "Resultado"],
                                              [[r["nombre"], r["espera_ms"], r["corte_s"], r["cola_al_volver"], r["recuperacion_s"], r.get("faltan"), r["estado"]] for r in cortes])]
    if tandas:
        out += ["## Conclusión de cada tanda\n", "```json\n" + json.dumps(tandas, ensure_ascii=False, indent=1) + "\n```\n"]
    return "\n".join(out)


def figura(rs: list[dict], tandas: dict[str, dict], destino: Path, nota: str = "") -> bool:
    """Dos paneles: la capacidad confirmada de cada reparto y la latencia media por tramo, antes y después."""
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt

    repartos = [(n, tandas[t]["confirmado"]) for t, n in (("a1", "Límites de la tesis"), ("a2", "Límite agotado,\nduplicado"), ("a3", "Dos copias\ndel núcleo")) if tandas.get(t, {}).get("confirmado")]
    esperas = [100] + ([tandas["b1"]["queda"]] if tandas.get("b1", {}).get("queda", 100) != 100 else [])
    barras = []
    for carga, titulo in CARGAS.items():
        for e in esperas:
            grupo = [todas(r) for r in rs if r["tipo"] == "latencia" and r["espera_ms"] == e and r["con_adaptadores"] == (carga == "adaptadores") and r["estado"] == "sostiene"]
            if grupo:
                barras.append((titulo, e, [statistics.mean(g[t]["media"] for g in grupo) for t, _, _ in TRAMOS]))
    if not repartos or not barras:
        return False
    plt.rcParams.update({"font.family": ["Segoe UI", "DejaVu Sans"], "font.size": 10, "text.color": TINTA, "axes.labelcolor": TINTA_2, "xtick.color": TINTA_2, "ytick.color": TINTA})
    fig, (a, b) = plt.subplots(1, 2, figsize=(12, 4.6), gridspec_kw={"width_ratios": [1, 1.5]}, facecolor="white")
    for ax in (a, b):
        ax.spines[["top", "right", "left"]].set_visible(False)
        ax.spines["bottom"].set_color(LINEA)
        ax.tick_params(length=0)
        ax.xaxis.grid(True, color=LINEA, linewidth=0.8)
        ax.set_axisbelow(True)
    y = range(len(repartos))
    a.barh(y, [v for _, v in repartos], height=0.42, color="#6a4ce2")
    for i, (_, v) in enumerate(repartos):
        a.text(v, i, f"  {v:,}".replace(",", "."), va="center", color=TINTA, fontweight="bold")
    a.set_yticks(y, [n for n, _ in repartos])
    a.set_xlim(0, 1.2 * max(v for _, v in repartos))
    a.set_title("Carga sostenida durante 15 minutos", loc="left", fontsize=12, fontweight="bold", pad=30)
    a.set_xlabel("eventos por segundo")

    # Un lugar libre entre las dos cargas.
    pos, lugar, anterior = [], 0.0, None
    for titulo, _, _ in barras:
        lugar += 0 if anterior is None else 1 if titulo == anterior else 1.9
        pos.append(lugar)
        anterior = titulo
    tope = max(sum(v) for _, _, v in barras)
    izquierda = [0.0] * len(barras)
    for k, (_, nombre, color) in enumerate(TRAMOS):
        valores = [v[k] for _, _, v in barras]
        b.barh(pos, valores, left=izquierda, height=0.5, color=color, label=nombre, edgecolor="white", linewidth=1.5)
        izquierda = [x + v for x, v in zip(izquierda, valores)]
    for p, total in zip(pos, izquierda):
        b.text(total, p, f"  {total:.0f}", va="center", color=TINTA, fontweight="bold")
    for titulo in dict.fromkeys(t for t, _, _ in barras):
        b.text(0, min(p for p, x in zip(pos, barras) if x[0] == titulo) - 0.42, titulo, color=TINTA_2, va="bottom")
    b.set_yticks(pos, [f"Espera de {e} ms" for _, e, _ in barras])
    b.set_xlim(0, 1.15 * tope)
    b.set_ylim(-0.95, max(pos) + 0.5)
    b.set_title("Latencia media por tramo", loc="left", fontsize=12, fontweight="bold", pad=30)
    b.set_xlabel("milisegundos, media de las corridas")
    b.legend(loc="lower left", bbox_to_anchor=(-0.01, 1.0), ncols=3, frameon=False, handlelength=0.9, handleheight=0.9, columnspacing=1.4, borderaxespad=0.2)
    for ax in (a, b):
        ax.invert_yaxis()
    fig.text(0.01, 0.01, nota + "Notebook x86 con Docker, presupuesto de 2 GB y 4 núcleos. Entre escalones no se midió.", color=TINTA_2, fontsize=8.5)
    fig.tight_layout(rect=(0, 0.04, 1, 1), w_pad=3)
    fig.savefig(destino, dpi=160)
    plt.close(fig)
    return True


def main() -> None:
    carpeta = Path(sys.argv[1]) if len(sys.argv) > 1 else AQUI / "resultados"
    rs = [json.loads(p.read_text(encoding="utf-8")) for p in carpeta.glob("*/resumen.json")]
    rs.sort(key=lambda r: r["comienzo"])
    tandas = {t: json.loads((carpeta / f"{t}.json").read_text(encoding="utf-8")) for t in ("a1", "a2", "a3", "b1", "b2") if (carpeta / f"{t}.json").exists()}
    (carpeta / "tablas.md").write_text(tablas(rs, tandas), encoding="utf-8")
    print(f"{len(rs)} corridas en {carpeta / 'tablas.md'}")
    print("figura.png lista" if figura(rs, tandas, carpeta / "figura.png") else "figura: faltan la tanda a1 o las de latencia")


if __name__ == "__main__":
    main()
