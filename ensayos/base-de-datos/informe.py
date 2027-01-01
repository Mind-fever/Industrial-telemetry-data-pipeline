"""Junta los resumen.json de resultados/ en una tabla por condición. Una fila por corrida, sin promedios."""

import json
from pathlib import Path

COLUMNAS = {
    1: [("esperados", "Esperados"), ("guardados", "Guardados"), ("faltan", "Faltan"), ("sobran", "Sobran"),
        ("cola_mediana_primeros", "Cola, primeros 5 min"), ("cola_mediana_ultimos", "Cola, últimos 5 min"), ("cola_maxima", "Cola máxima")],
    2: [("esperados", "Esperados"), ("guardados", "Guardados"), ("faltan", "Faltan"), ("sobran", "Sobran"), ("corte_s", "Corte (s)"),
        ("cola_maxima", "Cola máxima"), ("recuperacion_s", "Al día en (s)")],
    3: [("filas", "Filas"), ("p50_s", "p50 (s)"), ("p95_s", "p95 (s)"), ("max_s", "Máximo (s)"), ("disco_mib", "Disco (MiB)"), ("tabla_mib", "Tabla (MiB)")],
}
corridas = [json.loads(p.read_text(encoding="utf-8")) for p in Path(__file__).with_name("resultados").glob("*/resumen.json") if "corta" not in p.parent.name]
corridas.sort(key=lambda r: (r["base"] != "timescale", r["corrida"]))
for condicion, columnas in COLUMNAS.items():
    print(f"\n### Condición {condicion}\n")
    print("| Base | Corrida | " + " | ".join(t for _, t in columnas) + " | Sin memoria | Cumple |")
    print("|---|---|" + "---|" * (len(columnas) + 2))
    for r in (r for r in corridas if r["condicion"] == condicion):
        cumple = "inválida" if not r["valida"] else "sí" if r["cumple"] else "**no**"
        memoria = ", ".join(r["sin_memoria"] + r.get("sin_memoria_en_la_carga", [])) or "no"
        print(f"| {r['base']} | {r['corrida']} | " + " | ".join("-" if r[c] is None else str(r[c]) for c, _ in columnas) + f" | {memoria} | {cumple} |")
print("\n### Recursos (CPU mediana en % de un núcleo y memoria máxima)\n")
for r in (r for r in corridas if r.get("recursos")):
    print(f"- {r['base']}, condición {r['condicion']}, corrida {r['corrida']}: " +
          "; ".join(f"{n.removesuffix('-1')} {v['cpu_mediana']:.0f} %, {v['memoria_max']}" for n, v in r["recursos"].items()))
