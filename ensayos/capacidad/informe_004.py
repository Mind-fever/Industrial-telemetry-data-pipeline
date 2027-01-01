"""Tablas (tablas.md) y figura (figura.png y figura-en.png) de docs/v2/004, desde resultados-004/. Solo lee lo guardado: no mide ni decide nada.

    python informe_004.py [carpeta]

Se puede correr con la cola a medias: lo que falta aparece como "sin terminar".
"""

from __future__ import annotations

import csv
import json
import math
import statistics
import sys
from pathlib import Path

import reglas
import reglas_004 as r4
from informe import AQUI, LINEA, ROJO, TINTA, TINTA_2, VIOLETA, nats_pct, tabla, todas

PARTES = ("generador", "limite", "cpu", "corte", "correccion1", "correccion2")
NOMBRES = {"nats": "NATS", "influxdb": "InfluxDB", "nucleo": "el núcleo", "persistencia": "la persistencia"}
GRUPOS = {"recolector": "Recolector de memoria", "planificador": "Planificador de Go", "http": "HTTP", "json_y_transformacion": "JSON y transformación",
          "nats": "Publicación en NATS", "metricas_y_log": "Métricas y log", "otros": "Otros"}
COLORES = ["#257de0", "#f47230", "#00b894", "#f2a600", "#ee7fac", "#008a17", "#b8b8b8"]
SIN_TERMINAR = "Sin terminar: esta parte no tiene conclusión guardada."


# --- Leer ----------------------------------------------------------------------------------------------------

def leer(carpeta: Path) -> tuple[list[dict], dict[str, dict]]:
    """Todas las corridas, también las que no valen, las que dieron error y las cortadas; y la conclusión de cada parte."""
    partes = {p: json.loads((carpeta / f"{p}.json").read_text(encoding="utf-8")) for p in PARTES if (carpeta / f"{p}.json").exists()}
    usadas = {x["nombre"] for xs in partes.get("cpu", {}).get("corridas", {}).values() for x in xs}
    rs = []
    for d in sorted(x for x in carpeta.iterdir() if x.is_dir() and not x.name.startswith("corta-") and x.name != r4.REGLA_ANTERIOR):
        parte = d.name.split("-")[0]
        if not (d / "resumen.json").exists():
            error = (d / "error.txt").exists()
            rs.append({"nombre": d.name, "parte": parte, "completa": False, "estado": "error" if error else "cortada",
                       "motivos": [r4.ultima_linea(d / "error.txt") if error else "se cortó a la mitad"]})
            continue
        r = r4.con_energia(json.loads((d / "resumen.json").read_text(encoding="utf-8")), d)
        if parte in ("cpu", "correccion1", "correccion2") and r["estado"] != "no vale":
            faltan = r4.faltan_para_la_cpu(r, bool(r.get("perfil_s")))
            if not faltan and parte == "cpu" and usadas and r["nombre"] not in usadas:
                faltan = ["la cola no la usó: el perfil no se podía leer"]
            if faltan:
                r |= {"estado": "no vale", "motivos": faltan + r["motivos"]}
        if parte == "generador":
            r["atrasos"] = r4.atrasos_del_generador(r, d) or (None, None)
        if (d / "notebook.csv").exists():
            with (d / "notebook.csv").open(encoding="utf-8") as f:
                r["picos"] = sum(float(x["cpu_total_pct"] or 0) > reglas.CPU_NOTEBOOK for x in csv.DictReader(f) if float(x["segundo"]) >= 0)
        rs.append({"motivos": []} | r | {"parte": parte, "completa": True, "estado": r.get("estado", "terminó")})
    rs.sort(key=lambda r: r.get("comienzo", ""))
    return rs, partes


# --- Textos --------------------------------------------------------------------------------------------------

def miles(n: float) -> str:
    return f"{n:,.0f}".replace(",", ".")


def coma(x: float | None, d: int = 2) -> str:
    return "-" if x is None else f"{x:.{d}f}".replace(".", ",")


def ms(x: float | None) -> str:
    return "-" if x is None else "más de 2.000" if math.isinf(x) else str(x).replace(".", ",")


def pct(x: float | None) -> str:
    return "-" if x is None else r4.pct(x)


def lista(xs: list[str]) -> str:
    return "".join(f"- {x}\n" for x in xs)


def combo(clave: str) -> str:
    """'0.5 CPU, 2400 ev/s' -> '0,50 de CPU, 2.400 ev/s'."""
    cpu, carga = clave.removesuffix(" ev/s").split(" CPU, ")
    return f"{coma(float(cpu))} de CPU, {miles(int(carga))} ev/s"


def conclusion_generador(d: dict | None) -> list[str]:
    if d is None:
        return [SIN_TERMINAR]
    out = [f"Con {miles(x['carga'])} ev/s no pasó. " + ". ".join(f"Con {k} de demora: {'; '.join(v)}" for k, v in x["problemas"].items()) + "." for x in d["intentos"] if x["problemas"]]
    if d["carga_maxima"]:
        return out + [f"Pasó con {miles(d['intentos'][-1]['carga'])} ev/s. Carga máxima del ensayo: {miles(d['carga_maxima'])} ev/s."]
    return out + ["No pasó ninguna carga: la pregunta 1 no se hizo."]


def _limite_duplicado(x: dict) -> str:
    return f"{'la memoria' if x['recurso'] == 'memoria' else 'la CPU'} de {NOMBRES[x['servicio']]}".replace("de el", "del")


def tope_del_generador(d: dict) -> bool:
    """La búsqueda terminó porque el generador no daba para más, y no por una falla, por la notebook ni por el tiempo."""
    return not d["fallo"] and not d["notebook"] and not d["llego_al_tope"] and d["carga_maxima"] < max(r4.ESCALONES)


def conclusion_limite(d: dict | None) -> list[str]:
    if d is None:
        return [SIN_TERMINAR]
    out, f = [], d["fallo"]
    if f:
        out.append(f"El primer escalón que falló dos veces es {miles(f['carga'])} ev/s: falló {f['fallas']} de {f['corridas']}.")
        if f["falta_la_tercera"]:
            out.append("La tercera corrida no se hizo: se llegó al tope de 5 h." if d["llego_al_tope"] else "La tercera corrida no cuenta: el límite fue de la notebook.")
    elif d["corridas"]:
        out.append(f"Ningún escalón falló dos veces hasta {miles(max(x['carga'] for x in d['corridas']))} ev/s, la carga más alta que se probó. No se encontró el límite.")
        if tope_del_generador(d):
            out.append(f"No se probó más arriba porque el generador no pasó la comprobación con más carga: el tope de {miles(d['carga_maxima'])} ev/s es suyo, no del sistema.")
    else:
        out.append("No hay corridas que cuenten.")
    if d["notebook"]:
        out.append(f"A {miles(d['notebook'])} ev/s el límite fue de la notebook, no del sistema. La búsqueda terminó ahí.")
    if d["llego_al_tope"]:
        out.append("Se llegó al tope de 5 h: lo que sigue es lo que hay hasta ahí.")
    out.append(f"Capacidad confirmada, 3 de 3: {miles(d['confirmado'])} ev/s." if d["confirmado"] else "Ningún escalón quedó confirmado con 3 de 3.")
    if d["inestables"]:
        out.append(f"Inestables, con una falla y dos sostenidas: {', '.join(miles(x) + ' ev/s' for x in d['inestables'])}.")
    if f:
        out += _conclusion_causa(d["causa"])
    return out


def _conclusion_causa(causa: dict | None) -> list[str]:
    if causa is None:
        return ["La causa no se llegó a probar."]
    out = [f"Al duplicar solo {_limite_duplicado(x)}: {x['resultado']}." for x in causa["intentos"]]
    if causa["probada"]:
        s, r = causa["probada"]
        return out + [f"Causa probada: {_limite_duplicado({'servicio': s, 'recurso': r})}."]
    if not out:
        return ["Causa no identificada: ningún servicio llegó al 85 % de su memoria ni al 95 % de su CPU."]
    if any(x["resultado"] == "sin terminar" for x in causa["intentos"]):
        return out + ["Causa sin identificar: la prueba no se terminó."]
    return out + ["Causa no identificada. Puede ser la suma de dos límites, y eso no se probó."]


def incompletos(d: dict) -> set[str]:
    """Las combinaciones con algún perfil que no llega al 90 % de la CPU del cgroup."""
    return {c for c, xs in d["corridas"].items() if any(x["nombre"] in d["perfiles_incompletos"] for x in xs)}


def combo_que_decide(d: dict) -> str:
    return f"1.0 CPU, {d['carga_que_decide']} ev/s"


def conclusion_cpu(d: dict | None) -> list[str]:
    if d is None:
        return [SIN_TERMINAR]
    out = []
    if d["no_repiten_la_003"]:
        out.append(f"La cuota llena de la 003 no se repitió con 256 lugares en: {'; '.join(map(combo, d['no_repiten_la_003']))}. El perfil no se usa para explicar la 003.")
    else:
        out.append("La cuota llena de la 003 se repitió con 256 lugares en las cuatro combinaciones.")
        if not d["explica_la_003"]:
            out.append("El perfil no se usa para explicar la 003, porque está incompleto en alguna de ellas.")
    if d["perfiles_incompletos"]:
        out.append(f"Perfil incompleto, con menos del 90 % de la CPU del cgroup: {', '.join(d['perfiles_incompletos'])}.")
    fallaron = [x["nombre"] for xs in d["corridas"].values() for x in xs if x["estado"] != "sostiene"]
    if fallaron:
        out.append(f"No se sostuvieron: {', '.join(fallaron)}.")
    for c, g in d["grupos"].items():
        if c not in incompletos(d):
            out.append(f"Con {combo(c)}, " + (f"el grupo mayor en las 3 corridas es {GRUPOS[g['principal']]} ({_rango_pct(g['partes'][g['principal']])})." if g["principal"]
                                             else "ningún grupo es el mayor en las 3 corridas."))
    x = d["de_600_a_2400"]
    if x:
        out.append(f"De 600 a 2.400 ev/s con 1,00 de CPU, el núcleo pasó de {coma(x['nucleos_a_600'], 3)} a {coma(x['nucleos_a_2400'], 3)} núcleos: {coma(x['veces'])} veces. "
                   + ("Creció en proporción a la carga." if x["en_proporcion"] else f"Creció menos que la carga: en proporción habría usado {coma(4 * x['nucleos_a_600'], 3)}."))
    else:
        out.append("La comparación de 600 a 2.400 ev/s no se hizo: alguna corrida llenó la cuota o falló.")
    decide = d["carga_que_decide"]
    if decide is None:
        out.append("No se corrige nada: el núcleo llenó su cuota también a 600 ev/s con 1,00 de CPU.")
    elif combo_que_decide(d) in incompletos(d):
        out.append(f"No se corrige nada: la carga que decide es {miles(decide)} ev/s, y ahí el perfil está incompleto.")
    else:
        out.append(f"La carga que decide una corrección es {miles(decide)} ev/s. " + (f"Llegan al 10 % de la CPU en las 3 corridas: {', '.join(_candidato(c) for c in d['candidatos'])}."
                                                                                    if d["candidatos"] else "No hay candidatos para corregir."))
    return out


def _candidato(c: str) -> str:
    return GRUPOS[c.removeprefix("grupo ")] if c.startswith("grupo ") else f"`{c}`"


def _rango_pct(xs: list[float]) -> str:
    a, b = pct(min(xs)), pct(max(xs))
    return a if a == b else f"{a.removesuffix(' %')} a {b}"


def conclusion_corte(d: dict | None) -> list[str]:
    if d is None:
        return [SIN_TERMINAR]
    out = ["La espera de 20 ms aguantó el corte de 10 minutos en las 3 corridas."] if d["aguanta"] else [f"La espera de 20 ms no cumplió. {'; '.join(d['motivos'])}."]
    suma = d["cpu_de_mas_antes_del_corte"]
    out.append("Sin observación de la CPU antes del corte." if suma is None else f"CPU de más que con 100 ms, antes del corte: {coma(suma, 3)} núcleos (tope: 0,05).")
    return out + [("Se cumple" if d["proponer_el_cambio"] else "No se cumple") + " la regla para proponer 20 ms como valor por defecto. El valor sigue en 100 ms: lo decide Santiago."]


def conclusion_correccion(d: dict) -> list[str]:
    return [f"Núcleo a {miles(d['carga'])} ev/s, µs de CPU por evento: {', '.join(coma(x, 1) for x in d['us_antes'])} antes y {', '.join(coma(x, 1) for x in d['us_despues'])} después.",
            "El cambio se queda." if d["se_queda"] else f"El cambio se revierte: {'; '.join(d['motivos'])}."]


# --- Tablas --------------------------------------------------------------------------------------------------

def tablas(rs: list[dict], partes: dict[str, dict]) -> str:
    completas = [r for r in rs if r["completa"]]
    de = lambda *ps: [r for r in completas if r["parte"] in ps]
    motivos = lambda r: "; ".join(r["motivos"]).replace("|", "/") or "-"
    cuantas = lambda e: sum(r["estado"] == e for r in rs)
    out = ["# Tablas de la etapa 004\n", "Generadas por `informe_004.py`. Incluyen las corridas que fallaron, las que no valen, los errores y las cortadas.\n",
           f"Corridas: {len(rs)}. Válidas: {len(completas) - cuantas('no vale')}. No valen: {cuantas('no vale')}. Con error del script: {cuantas('error')}. Cortadas: {cuantas('cortada')}.\n"]
    malas = [r for r in rs if r["estado"] in ("no vale", "error", "cortada")]
    if malas:
        out += ["## Corridas que no cuentan\n", tabla(["Corrida", "Qué pasó", "Motivo"], [[r["nombre"], r["estado"], motivos(r)] for r in malas])]

    out += ["## El generador\n", lista(conclusion_generador(partes.get("generador")))]
    if de("generador"):
        g = lambda r, k: (r.get("generador") or {}).get(k)
        out.append(tabla(["Corrida", "Atraso máx., primeros 20 s (ms)", "Atraso máx., después (ms)", "Reintentos", "Enviados", "Previstos", "CPU de la notebook, mayor mediana de un minuto (%)"],
                         [[r["nombre"], *r["atrasos"], g(r, "reintentos"), g(r, "enviados"), g(r, "previstos"), _notebook(r)] for r in de("generador")]))

    out += ["## Pregunta 1. El primer límite\n", lista(conclusion_limite(partes.get("limite")))]
    clase = {x["nombre"]: x["resultado"] for x in partes.get("limite", {}).get("corridas", [])}
    if de("limite", "causa"):
        out += ["Resultado: `pico` y `notebook` no cuentan como falla del sistema.\n",
                tabla(["Corrida", "ev/s", "Min", "Cambio en los límites", "Resultado", "Faltan", "Reintentos", "Atraso (s)", "Cola, min 2", "Cola, último min", "p95 (ms)", "CPU del núcleo (% de su cuota)",
                       "NATS, máx. (% de su memoria)", "Notebook (%)", "Picos", "Motivos"],
                      [[r["nombre"], miles(r["carga"]), r["segundos"] // 60, _cambios(r), clase.get(r["nombre"], r["estado"]), r.get("faltan"), (r.get("generador") or {}).get("reintentos"),
                        coma((r.get("generador") or {}).get("atraso_max_ms", 0) / 1000), r.get("cola_segundo_minuto"), r.get("cola_ultimo_minuto"), ms(todas(r).get("total", {}).get("p95")), _cuota(r), _nats(r),
                        _notebook(r), r.get("picos"), motivos(r)] for r in de("limite", "causa")])]

    d = partes.get("cpu")
    out += ["## Pregunta 2. La CPU del núcleo\n", lista(conclusion_cpu(d))]
    if de("cpu"):
        out.append(tabla(["Corrida", "Resultado", "CPU del núcleo (núcleos)", "% de su cuota", "p95 (ms)", "Motivos"],
                         [[r["nombre"], r["estado"], r["contenedores"].get("nucleo", {}).get("cpu_nucleos"), _cuota(r), ms(todas(r).get("total", {}).get("p95")), motivos(r)] for r in de("cpu")]))
    if d:
        malos = incompletos(d)
        out += ["### En qué gasta\n", "Parte de la CPU del perfil, en las 3 corridas." + (" Con el perfil incompleto, no se usa para concluir." if malos else "") + "\n",
                tabla(["Combinación", *GRUPOS.values(), "Perfil"], [[combo(c), *(_rango_pct(g["partes"][x]) for x in GRUPOS), "incompleto" if c in malos else "completo"] for c, g in d["grupos"].items()]),
                "### Cuánto cuesta un evento\n", "Solo con la cuota sin llenar y todas las corridas sostenidas.\n",
                tabla(["Combinación", "µs de CPU por evento, por corrida"], [[combo(c), ", ".join(coma(x, 1) for x in d["us_por_evento"][c]) if c in d["us_por_evento"] else f"no se calcula: {'; '.join(d['sin_us_por_evento'][c])}"]
                                                                            for c in d["corridas"]]),
                "### Cuánto altera el perfil\n",
                tabla(["Combinación", "p95", "CPU", "Más del 5 %"], [[combo(c), _con_signo(x["p95"]), _con_signo(x["cpu"]) if "cpu" in x else "cuota llena", "sí" if x["mas_del_5"] else "no"] for c, x in d["altera"].items()])]
        if d["de_600_a_2400"]:
            out += ["### De 600 a 2.400 ev/s, por grupo\n", "Núcleos de CPU, en las corridas con perfil." + (" Están incompletos: la suma no llega a la CPU real y no se usa para concluir." if {"1.0 CPU, 600 ev/s", "1.0 CPU, 2400 ev/s"} & malos else "") + "\n",
                    tabla(["Grupo", "600 ev/s", "2.400 ev/s"], [[GRUPOS[g], coma(a, 3), coma(b, 3)] for g, (a, b) in d["de_600_a_2400"]["por_grupo"].items()])]

    out += ["## Pregunta 3. El corte de 10 minutos\n", lista(conclusion_corte(partes.get("corte")))]
    if de("corte"):
        fase = lambda r, f: coma(((r.get("cpu_por_fase") or {}).get(f) or {}).get("total"), 3)
        out.append(tabla(["Corrida", "Espera (ms)", "Resultado", "Esperados", "Faltan", "Con otro valor", "Sobran", "Reentregas", "Corte (s)", "Cola al volver", "Al día en (s)", "CPU antes", "CPU durante", "CPU después", "Motivos"],
                         [[r["nombre"], r["espera_ms"], r["estado"], *(r.get(k) for k in ("esperados", "faltan", "valor_distinto", "sobran", "reentregas", "corte_s", "cola_al_volver", "recuperacion_s")),
                           *(fase(r, f) for f in ("antes", "durante", "despues")), motivos(r)] for r in de("corte")]))

    for p in ("correccion1", "correccion2"):
        if p in partes:
            out += [f"## Corrección {p[-1]}\n", lista(conclusion_correccion(partes[p]))]
        if de(p):
            out.append(tabla(["Corrida", "Resultado", "CPU del núcleo (núcleos)", "% de su cuota", "p95 (ms)", "Motivos"],
                             [[r["nombre"], r["estado"], r["contenedores"].get("nucleo", {}).get("cpu_nucleos"), _cuota(r), ms(todas(r).get("total", {}).get("p95")), motivos(r)] for r in de(p)]))

    recursos = [r for r in completas if r.get("contenedores")]
    if recursos:
        out += ["## Recursos de cada corrida\n", "El tiempo frenado se informa y no decide.\n",
                tabla(["Corrida", "Contenedor", "CPU (núcleos)", "Límite", "Frenado (%)", "Memoria sin caché, máx. (MiB)", "Límite (MiB)"],
                      [[r["nombre"], n, c.get("cpu_nucleos"), c["limite_cpu"], round(100 * c["frenado"], 1) if c.get("frenado") is not None else None, c.get("rss_max_mib"), round(c["limite_mib"])]
                       for r in recursos for n, c in r["contenedores"].items()])]
    return "\n".join(out)


def _con_signo(x: float) -> str:
    return "sin valor: p95 de más de 2 s" if math.isinf(x) else ("+" if x > 0 else "") + pct(x)


def _notebook(r: dict) -> float | None:
    return max((x for x in (r.get("notebook") or {}).get("cpu_por_minuto", []) if x is not None), default=None)


def _cuota(r: dict) -> str:
    c = r["contenedores"].get("nucleo", {})
    return "-" if c.get("cpu_nucleos") is None else pct(c["cpu_nucleos"] / c["limite_cpu"])


def _nats(r: dict) -> float | None:
    return nats_pct(r) if r["contenedores"].get("nats", {}).get("rss_max_mib") is not None else None


def _cambios(r: dict) -> str:
    return ", ".join(f"{k}={v}" for k, v in r["cambios"].items() if (k, v) not in r4.BASE.items()) or "-"


# --- Figura --------------------------------------------------------------------------------------------------

TEXTOS = {
    "es": {"a": "Corridas a cada carga", "ax": "eventos por segundo", "15": "sostuvo 15 min", "10": "sostuvo 10 min", "x": "falló", "nc": "no cuenta", "base": "Núcleo con\n0,50 de CPU",
           "doble": {"memoria": "{} con el\ndoble de memoria", "cpu": "{} con el\ndoble de CPU"}, "servicio": {"nats": "NATS", "influxdb": "InfluxDB", "nucleo": "Núcleo", "persistencia": "Persistencia"},
           "conf": "{} confirmado", "inestable": "falló\n{} de {}", "b": "En qué gasta CPU el núcleo", "b2": "CPU del núcleo, con 1,00 de cuota", "b2x": "núcleos de CPU, promedio de 3 corridas sin perfil", "real": "medida", "prop": "si creciera igual que la carga", "sin_probar": "no se probó:\ntope del\ngenerador", "bx": "% del perfil, promedio de 3 corridas", "bar": "{} CPU\n{} ev/s", "grupos": list(GRUPOS.values()), "inc": "perfil incompleto",
           "c": "Hasta ponerse al día", "cx": "segundos, después de 10 min sin la base", "espera": "Espera de\n{} ms", "bien": "sin pérdidas ni duplicados", "mal": "falló", "nunca": "no se puso al día",
           "nada": "Sin terminar", "miles": ".", "dec": ",", "pie": "Una notebook x86 con Docker e InfluxDB. Carga directa al núcleo, sin los adaptadores."},
    "en": {"a": "Runs at each load", "ax": "events per second", "15": "held 15 min", "10": "held 10 min", "x": "failed", "nc": "not counted", "base": "Core with\n0.50 CPU",
           "doble": {"memoria": "{} with twice\nthe memory", "cpu": "{} with twice\nthe CPU"}, "servicio": {"nats": "NATS", "influxdb": "InfluxDB", "nucleo": "Core", "persistencia": "Persistence"},
           "conf": "{} confirmed", "inestable": "failed\n{} of {}", "b": "Where the core spends CPU", "b2": "Core CPU, with a 1.00 quota", "b2x": "CPU cores, average of 3 runs without the profiler", "real": "measured", "prop": "if it grew as much as the load", "sin_probar": "not tested:\nload generator\nlimit", "bx": "% of the profile, average of 3 runs", "bar": "{} CPU\n{} events/s",
           "grupos": ["Garbage collector", "Go scheduler", "HTTP", "JSON and mapping", "Publishing to NATS", "Metrics and log", "Other"], "inc": "incomplete profile",
           "c": "Time to catch up", "cx": "seconds, after 10 min without the database", "espera": "{} ms\nbatch wait", "bien": "nothing lost or duplicated", "mal": "failed", "nunca": "did not catch up",
           "nada": "Not finished", "miles": ",", "dec": ".", "pie": "One x86 laptop with Docker and InfluxDB. Load sent straight to the core, without the adapters."},
}


def figura(rs: list[dict], partes: dict[str, dict], destino: Path, idioma: str = "es") -> None:
    """Un panel por pregunta. Las corridas van una por una; el promedio se usa solo en el reparto del perfil, y los valores están en las tablas."""
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt

    t = TEXTOS[idioma]
    plt.rcParams.update({"font.family": ["Segoe UI", "DejaVu Sans"], "font.size": 10, "text.color": TINTA, "axes.labelcolor": TINTA_2, "xtick.color": TINTA_2, "ytick.color": TINTA})
    fig, ejes = plt.subplots(1, 3, figsize=(17, 5.4), gridspec_kw={"width_ratios": [1.15, 1.35, 0.8]}, facecolor="white")
    d = partes.get("cpu")
    # Con todos los perfiles incompletos, el reparto por grupos no se muestra: se muestra la CPU total, que sale del cgroup.
    medio = (_panel_carga, t["b2"], t["b2x"]) if d and d["de_600_a_2400"] and incompletos(d) == set(d["corridas"]) else (_panel_cpu, t["b"], t["bx"])
    dibujos = [(_panel_limite, partes.get("limite")), (medio[0], d), (_panel_corte, partes.get("corte"))]
    for ax, (dibujar, d), titulo, x in zip(ejes, dibujos, (t["a"], medio[1], t["c"]), (t["ax"], medio[2], t["cx"])):
        ax.spines[["top", "right", "left"]].set_visible(False)
        ax.spines["bottom"].set_color(LINEA)
        ax.tick_params(length=0)
        ax.set_title(titulo, loc="left", fontsize=12, fontweight="bold", pad=48)
        if not d or not (d.get("corridas") or d.get("grupos")):
            ax.set(xticks=[], yticks=[])
            ax.text(0.5, 0.5, t["nada"], transform=ax.transAxes, ha="center", va="center", color=TINTA_2)
            continue
        ax.xaxis.grid(True, color=LINEA, linewidth=0.8)
        ax.set_axisbelow(True)
        ax.set_xlabel(x)
        dibujar(ax, d, t)
        ax.invert_yaxis()
        ax.legend(loc="lower left", bbox_to_anchor=(-0.02, 1.0), ncols=2 if dibujar is not _panel_cpu else 4, frameon=False, handlelength=0.9, handleheight=0.9, handletextpad=0.5, columnspacing=1.1,
                  borderaxespad=0.2, fontsize=9)
    fig.text(0.01, 0.01, t["pie"], color=TINTA_2, fontsize=8.5)
    fig.tight_layout(rect=(0, 0.04, 1, 1), w_pad=3)
    fig.savefig(destino, dpi=160)
    plt.close(fig)


def _numero(n: int, t: dict) -> str:
    return f"{n:,}".replace(",", t["miles"])


def _panel_limite(ax, d: dict, t: dict) -> None:
    filas = [r4.BASE]
    for x in d["corridas"]:
        if x["cambios"] not in filas:
            filas.append(x["cambios"])
    nombres = [t["base"]]
    for f in filas[1:]:
        x = next(x for x in d["causa"]["intentos"] if x.get("cambios") == f)
        nombres.append(t["doble"][x["recurso"]].format(t["servicio"][x["servicio"]]))
    puntos: dict[tuple[int, int], list[dict]] = {}
    for x in d["corridas"]:
        puntos.setdefault((filas.index(x["cambios"]), x["carga"]), []).append(x)
    for (fila, carga), xs in puntos.items():
        for i, x in enumerate(xs):
            y = fila + min(0.15, 0.6 / len(xs)) * (i - (len(xs) - 1) / 2)
            if x["resultado"] == "falla":
                ax.scatter(carga, y, s=75, marker="x", color=ROJO, linewidths=2.4, zorder=3)
            elif x["resultado"] == "sostiene":
                ax.scatter(carga, y, s=85, facecolor=VIOLETA if x["segundos"] >= 900 else "white", edgecolor=VIOLETA, linewidths=1.8, zorder=3)
            else:
                ax.scatter(carga, y, s=60, marker="s", facecolor="white", edgecolor=TINTA_2, linewidths=1.4, zorder=3)
    if d["confirmado"]:
        ax.text(d["confirmado"], -0.36, t["conf"].format(_numero(d["confirmado"], t)), ha="center", va="bottom", fontweight="bold")
    ax.scatter([], [], s=85, facecolor=VIOLETA, edgecolor=VIOLETA, label=t["15"])
    ax.scatter([], [], s=85, facecolor="white", edgecolor=VIOLETA, linewidths=1.8, label=t["10"])
    ax.scatter([], [], s=75, marker="x", color=ROJO, linewidths=2.4, label=t["x"])
    if any(x["resultado"] in ("pico", "notebook") for x in d["corridas"]):
        ax.scatter([], [], s=60, marker="s", facecolor="white", edgecolor=TINTA_2, linewidths=1.4, label=t["nc"])
    for carga in d["inestables"]:  # a la vista, al lado del confirmado
        xs = [x["resultado"] for x in d["corridas"] if x["carga"] == carga and x["cambios"] == r4.BASE and x["resultado"] in ("falla", "sostiene")]
        ax.text(carga, 0.26, t["inestable"].format(xs.count("falla"), len(xs)), ha="center", va="top", color=ROJO, fontweight="bold")
    if tope_del_generador(d):
        ax.axvspan(d["carga_maxima"], 5150, color=LINEA, alpha=0.45, linewidth=0)
        ax.text((d["carga_maxima"] + 5150) / 2, (len(filas) - 1) / 2, t["sin_probar"], ha="center", va="center", color=TINTA_2)
    ax.set_yticks(range(len(filas)), nombres)
    ax.set_ylim(-0.65, len(filas) - 0.45)
    ax.set_xticks(r4.ESCALONES, [_numero(x, t) for x in r4.ESCALONES])
    ax.set_xlim(2150, 5150)


def _panel_cpu(ax, d: dict, t: dict) -> None:
    combos = sorted(d["grupos"], key=lambda c: (float(c.split()[0]), int(c.split()[2])))
    izquierda = [0.0] * len(combos)
    for g, nombre, color in zip(GRUPOS, t["grupos"], COLORES):
        valores = [100 * statistics.mean(d["grupos"][c]["partes"][g]) for c in combos]
        ax.barh(range(len(combos)), valores, left=izquierda, height=0.6, color=color, label=nombre, edgecolor="white", linewidth=1.5)
        for y, (a, v) in enumerate(zip(izquierda, valores)):
            if v >= 7:
                ax.text(a + v / 2, y, f"{v:.0f}", ha="center", va="center", fontsize=9, color="white" if color in ("#257de0", "#008a17") else TINTA)
        izquierda = [a + v for a, v in zip(izquierda, valores)]
    for y, c in enumerate(combos):
        if c in incompletos(d):
            ax.text(101, y, t["inc"].replace(" ", "\n"), va="center", fontsize=8.5, color=ROJO)
    ax.set_yticks(range(len(combos)), [t["bar"].format(f"{float(c.split()[0]):.2f}".replace(".", t["dec"]), _numero(int(c.split()[2]), t)) for c in combos])
    ax.set_ylim(-0.6, len(combos) - 0.4)
    ax.set_xlim(0, 113 if incompletos(d) else 101)
    ax.set_xticks(range(0, 101, 20))


def _panel_carga(ax, d: dict, t: dict) -> None:
    """La CPU medida a 600 y a 2.400 ev/s, al lado de la que usaría a 2.400 si creciera en proporción."""
    x = d["de_600_a_2400"]
    a, b = x["nucleos_a_600"], x["nucleos_a_2400"]
    ax.barh([0, 1], [a, b], height=0.5, color=COLORES[0], label=t["real"])
    ax.barh([1], [4 * a - b], left=[b], height=0.5, facecolor="white", edgecolor=TINTA_2, linewidth=1.2, linestyle="--", label=t["prop"])
    n = lambda v: f"{v:.2f}".replace(".", t["dec"])
    for y, v in ((0, a), (1, b)):
        ax.text(v - 0.01, y, n(v), ha="right", va="center", color="white", fontweight="bold")
    ax.text(4 * a - 0.01, 1, n(4 * a), ha="right", va="center", color=TINTA_2)
    ax.set_yticks([0, 1], [f"{_numero(c, t)} {'ev/s' if t['dec'] == ',' else 'events/s'}" for c in (600, 2400)])
    ax.set_ylim(-0.6, 1.55)
    ax.set_xlim(0, 1.05 * max(4 * a, b))
    ax.xaxis.set_major_formatter(lambda v, _: f"{v:.1f}".replace(".", t["dec"]))


def _panel_corte(ax, d: dict, t: dict) -> None:
    llegaron = [x["recuperacion_s"] for x in d["corridas"] if x["recuperacion_s"] is not None]
    tope = 1.25 * max(llegaron, default=10)
    for fila, espera in enumerate((100, 20)):
        xs = [x for x in d["corridas"] if f"-{espera}ms-" in x["nombre"]]
        for i, x in enumerate(xs):
            y = fila + 0.17 * (i - (len(xs) - 1) / 2)
            s, bien = x["recuperacion_s"], x["estado"] == "sostiene"
            ax.scatter(tope if s is None else s, y, s=85 if bien else 75, marker="o" if bien else "x", color=VIOLETA if bien else ROJO, linewidths=1.8 if bien else 2.4, zorder=3)
            if s is None:
                ax.text(0.97 * tope, y, t["nunca"], ha="right", va="center", fontsize=9, color=TINTA_2)
    ax.scatter([], [], s=85, color=VIOLETA, label=t["bien"])
    if any(x["estado"] != "sostiene" for x in d["corridas"]):
        ax.scatter([], [], s=75, marker="x", color=ROJO, linewidths=2.4, label=t["mal"])
    ax.set_yticks((0, 1), [t["espera"].format(e) for e in (100, 20)])
    ax.set_ylim(-0.6, 1.55)
    ax.set_xlim(0, 1.06 * tope)


def main() -> None:
    carpeta = Path(sys.argv[1]) if len(sys.argv) > 1 else AQUI / "resultados-004"
    if not carpeta.is_dir():
        raise SystemExit(f"no existe {carpeta}: todavía no se midió nada")
    rs, partes = leer(carpeta)
    (carpeta / "tablas.md").write_text(tablas(rs, partes), encoding="utf-8", newline="\n")
    for nombre, idioma in (("figura.png", "es"), ("figura-en.png", "en")):
        figura(rs, partes, carpeta / nombre, idioma)
    print(f"{len(rs)} corridas en {carpeta / 'tablas.md'}. Partes terminadas: {', '.join(partes) or 'ninguna'}")


if __name__ == "__main__":
    main()
