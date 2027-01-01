"""Las reglas de docs/v2/005, sin Docker: leen lo que dejó cada corrida y deciden. Se escribieron en la spec antes de medir."""

from __future__ import annotations

import csv
import functools
import gzip
import json
import math
import re
import statistics
from pathlib import Path

import perf
import perfil

DESDE = 20                  # s: antes, la corrida está arrancando
CUOTA = 0.90                # de los períodos de CPU en los que NATS estuvo frenado
SIN_SALIR_S = 1.0           # atraso de los envíos: el límite de la 004
MEMORIA_ALTA = 0.87         # de GOMEMLIMIT, sin caché: los tramos sanos con los que se compara. Con 172 MiB son 150
RECOLECTOR, NO_FUE, VECES = 40, 25, 2    # % de la CPU de NATS, y contra los tramos sanos
REDONDEO_MB = 5
LENTA = 1.25                # cuánto más tarda el testigo que en los tramos sanos: la misma tolerancia que velocidad.py
TAN_LENTOS = 0.90           # y más que en el 90 % de los sanos: si no, esa lentitud es la de siempre
COBERTURA_FRENO = (80, 120) # % de perf en un freno: son pocas muestras, y no alcanza con pedir 90 a 110 en total
MUESTRAS_FRENO = 50
MINUTO_4 = 240
CPU_DEL_FRENO = 0.20        # núcleos del recolector: el 40 % de la cuota
GOMEMLIMITS = [345, 172, 144, 129, 115]
PICO_PCT, PICO_CERCA_S = 85, 10


def leer_json(a: Path) -> dict:
    return json.loads(a.read_text(encoding="utf-8"))


def por_segundo(carpeta: Path) -> dict[int, dict]:
    xs = [json.loads(x) for x in (carpeta / "generador.jsonl").read_text(encoding="utf-8").splitlines()]
    return {x["segundo"]: x for x in xs if "segundo" in x}


def completar(r: dict, segundos: dict[int, dict]) -> bool:
    """Si NATS se traba más de 30 s, el generador deja de enviar, o no llega a terminar. Esos segundos no faltan: no salió nada.

    Sin esto, los peores frenos serían los únicos que no cuentan. Devuelve si quedó completo."""
    g = r.get("generador")
    trabado = r.get("generador_termino") is False or bool(g) and g["enviados"] < g["previstos"] and g["causa_del_atraso"] == "sistema"
    if trabado and segundos:
        for s in range(max(segundos) + 1, r["segundos"]):
            segundos[s] = {"segundo": s, "envios": 0, "respuesta_p50_ms": 0.0}
    return set(range(r["segundos"])) <= segundos.keys()


# --- Qué es un freno -----------------------------------------------------------------------------------------

def sin_salir(segundos: dict[int, dict], carga: int, dura: int) -> dict[int, float]:
    """Cuántos segundos de envíos faltaba que salieran al terminar cada segundo. No usa el atraso que anota el generador: se anota recién al enviar."""
    salieron, out = 0, {}
    for s in range(dura):
        salieron += segundos.get(s, {}).get("envios", 0)
        out[s] = (carga * (s + 1) - salieron) / carga
    return out


def tramos(carpeta: Path) -> list[dict]:
    """Uno por cada dos lecturas del cgroup de NATS, con lo que hace falta para saber si es un freno."""
    r = leer_json(carpeta / "resumen.json")
    segundos = por_segundo(carpeta)
    completar(r, segundos)
    falta = sin_salir(segundos, r["carga"], r["segundos"])
    with (carpeta / "cgroup.csv").open(encoding="utf-8") as f:
        xs = [x for x in csv.DictReader(f) if x["contenedor"] == "nats"]
    out = []
    for a, b in zip(xs, xs[1:]):
        de, al = float(a["segundo"]), float(b["segundo"])
        if de < DESDE or al > r["segundos"]:
            continue
        periodos = int(b["nr_periods"]) - int(a["nr_periods"])
        t = {"de": de, "al": al, "uptime": [float(a["uptime"]), float(b["uptime"])], "cpu_ns": int(b["cpu_ns"]) - int(a["cpu_ns"]),
             "frenado": (int(b["nr_throttled"]) - int(a["nr_throttled"])) / periodos if periodos else 0.0,
             "sin_salir_s": max((falta[s] for s in range(int(de), int(al) + 1) if s in falta), default=0.0), "rss_mib": int(b["total_rss"]) / 2**20}
        lleno, parado = t["frenado"] >= CUOTA, t["sin_salir_s"] > SIN_SALIR_S
        t["clase"] = "freno" if lleno and parado else "cuota llena sin efecto" if lleno else "sin salir y sin cuota llena" if parado else "sano"
        out.append(t)
    return out


def juntar(ts: list[dict]) -> list[list[dict]]:
    """Los frenos: tramos seguidos cuentan como uno solo."""
    out: list[list[dict]] = []
    for antes, t in zip([None, *ts], ts):
        if t["clase"] == "freno":
            if antes and antes["clase"] == "freno":
                out[-1].append(t)
            else:
                out.append([t])
    return out


# --- El registro del recolector de Go ------------------------------------------------------------------------

PASADA = re.compile(r"\bgc (\d+) @([\d.]+)s \d+%: ([\d.]+)\+([\d.]+)\+([\d.]+) ms clock, [\d.]+\+([\d.]+)/([\d.]+)/([\d.]+)\+[\d.]+ ms cpu, (\d+)->(\d+)->(\d+) MB, (\d+) MB goal,.* (\d+) P\b")


def leer_registro(texto: str, proceso_desde: float) -> list[dict]:
    """Una por pasada, con la hora del mismo reloj que perf y el cgroup. El límite actúa si el objetivo es menor que el normal de Go, el doble de la memoria viva."""
    out: list[dict] = []
    for linea in texto.splitlines():
        if not (m := PASADA.search(linea)):
            continue
        desde = proceso_desde + float(m[2])
        x = {"n": int(m[1]), "desde": desde, "hasta": desde + sum(map(float, m.group(3, 4, 5))) / 1000, "fondo_ms": float(m[7]), "ocioso_ms": float(m[8]),
             "antes_mb": int(m[9]), "viva_mb": int(m[11]), "objetivo_mb": int(m[12]), "hilos": int(m[13])}
        x["limite"] = bool(out) and x["objetivo_mb"] < 2 * out[-1]["viva_mb"] - REDONDEO_MB
        out.append(x)
    return out


def registro_completo(ps: list[dict]) -> bool:
    return len(ps) > 1 and ps[0]["n"] <= 3 and len(ps) >= 0.99 * (ps[-1]["n"] - ps[0]["n"] + 1)


def pasadas_en(ps: list[dict], desde: float, hasta: float) -> list[dict]:
    """Las que corrieron en ese rato. Si no hubo ninguna, la última: su objetivo es el que seguía valiendo."""
    return [p for p in ps if p["desde"] < hasta and p["hasta"] > desde] or [p for p in ps if p["desde"] < desde][-1:]


# --- Qué hacía el recolector ---------------------------------------------------------------------------------

@functools.lru_cache(maxsize=None)
def parte_del_recolector(pila: tuple[str, ...]) -> str | None:
    if any(f.startswith("runtime.gcAssistAlloc") for f in pila):
        return "ayuda"
    if any(f.startswith("runtime.gcBgMarkWorker") for f in pila):
        return "marcado"
    return "resto" if any(perfil.RECOLECTOR.search(f) for f in pila) else None


def marca_de_nats(pila: tuple[str, ...]) -> bool:
    """Alcanza para decir de quién es: el recolector, o una función que no es del tiempo de ejecución de Go."""
    return parte_del_recolector(pila) is not None or any(not perf.es_de_go(f) for f in pila)


def recolector(ms: list[perf.Muestra], ps: list[dict]) -> dict:
    """Las partes, en % de la CPU de NATS. ps: las pasadas de ese rato.

    perf ve juntos el marcado de fondo y el ocioso, porque el compilador de Go los deja en la misma función. Cuánto de eso es ocioso sale de la proporción que anota el registro."""
    ns = {"ayuda": 0, "marcado": 0, "resto": 0, None: 0}
    for m in ms:
        ns[parte_del_recolector(perf.limpia(m.pila))] += m.ns
    total = sum(ns.values())
    fondo, ocioso = (sum(p[k] for p in ps) for k in ("fondo_ms", "ocioso_ms"))
    pct = lambda x: round(100 * x / total, 1) if total else 0.0
    de_ocioso = ns["marcado"] * (ocioso / (fondo + ocioso) if fondo + ocioso else 0)
    return {"muestras": len(ms), "total": pct(total - ns[None]), "ayuda": pct(ns["ayuda"]), "fondo": pct(ns["marcado"] - de_ocioso), "ocioso": pct(de_ocioso), "resto": pct(ns["resto"])}


def limite_actua(ps: list[dict]) -> bool:
    return bool(ps) and sum(p["limite"] for p in ps) > len(ps) / 2


def maquina_lenta(testigo: float | None, sanos: list[float]) -> bool | None:
    """None si no se sabe. Lenta es más que lo normal y más que lo que NATS aguanta casi siempre sin frenarse."""
    if testigo is None or len(sanos) < 3:
        return None
    ordenados = sorted(sanos)
    return testigo > LENTA * statistics.median(sanos) and testigo > ordenados[min(len(sanos) - 1, int(TAN_LENTOS * len(sanos)))]


def dictamen(x: dict) -> str:
    """Qué fue un freno. x: lo que arma evaluar. La máquina lenta va primero: con ella, lo que haga el recolector no prueba nada."""
    g = x["recolector"]
    if x["cobertura_pct"] is None or not COBERTURA_FRENO[0] <= x["cobertura_pct"] <= COBERTURA_FRENO[1] or g["muestras"] < MUESTRAS_FRENO:
        return "no se sabe: perf no lo cubrió bien"
    if x["maquina_lenta"] is None:
        return "no se sabe: faltan datos del testigo de velocidad"
    if x["maquina_lenta"]:
        return "pudo ser la máquina"
    if g["total"] <= NO_FUE or not x["limite"]:
        return "no fue el recolector"
    if x["recolector_sano"] is None:
        return "no se sabe: faltan tramos sanos con la memoria alta"
    if g["total"] >= RECOLECTOR and g["total"] >= VECES * x["recolector_sano"]:
        return "recolector" if g["total"] - g["ocioso"] >= RECOLECTOR else "recolector, sobre todo el ocioso"
    return "no se sabe: el recolector gastó algo intermedio"


# --- El ciclo de 15 s ----------------------------------------------------------------------------------------

def ciclo(segundos: dict[int, dict], desde: int, hasta: int, cada: int = 15) -> list[int]:
    """En qué segundos de cada vuelta el núcleo responde más lento que lo normal (más del doble de la mediana). Vacío si no se ve."""
    xs = {s: x["respuesta_p50_ms"] for s, x in segundos.items() if desde <= s < hasta}
    if len(xs) < 4 * cada:
        return []
    normal = statistics.median(xs.values())
    return [i for i in range(cada) if statistics.median(v for s, v in xs.items() if s % cada == i) > 2 * normal]


def donde_cae(segundos: dict[int, dict], carga: int, freno: list[dict]) -> dict:
    """Si el freno empezó en la parte lenta del ciclo. Con 4 o 5 segundos lentos de cada 15, caer adentro por azar pasa casi 1 de cada 3 veces."""
    # Empezó en el primer segundo en que salió menos del 90 % de la carga, yendo hacia atrás desde el tramo.
    s = int(freno[0]["al"])
    while s - 1 in segundos and segundos[s - 1]["envios"] < 0.9 * carga:
        s -= 1
    lentos = ciclo(segundos, DESDE, s)
    despues = ciclo(segundos, int(freno[-1]["al"]) + 10, max(segundos, default=0) + 1)
    return {"empezo": s, "segundo_del_ciclo": s % 15, "lentos_antes": lentos, "lentos_despues": despues, "cae_adentro": s % 15 in lentos if lentos else None}


# --- Una corrida entera --------------------------------------------------------------------------------------

def evaluar(carpeta: Path) -> dict:
    """Si vale, y cada freno con lo que se vio. Sale solo de lo guardado: se puede repetir."""
    r, motivos = leer_json(carpeta / "resumen.json"), []
    if r["estado"] == "no vale":
        motivos += r["motivos"]
    segundos = por_segundo(carpeta)
    if not completar(r, segundos):
        motivos.append("el envío por segundo está incompleto")
    ts = tramos(carpeta)
    nats = r["contenedores"]["nats"]
    x = {"nombre": r["nombre"], "estado": r["estado"], "motivos_de_la_004": r["motivos"], "sin_memoria": nats["sin_memoria"], "failcnt": nats.get("failcnt"), "perdidas": [r.get(k) for k in ("faltan", "sobran", "valor_distinto")],
         "tramos": ts, "frenos": []}
    clases = [t["clase"] for t in ts]
    x["cuenta"] = {c: clases.count(c) for c in ("freno", "cuota llena sin efecto", "sin salir y sin cuota llena", "sano")}

    testigo = perf.leer_testigo(carpeta) if (carpeta / "testigo.jsonl").exists() else []
    x["testigo_gasta"] = perf.gasto_del_testigo(testigo)
    if x["testigo_gasta"] is None or x["testigo_gasta"] > perf.TESTIGO_GASTA:
        motivos.append(f"el testigo de velocidad no sirve: gastó {x['testigo_gasta']} núcleos")
    for t in ts:
        t["testigo_us"] = perf.testigo_en(testigo, *t["uptime"])

    # Una corrida que falló por atraso sigue valiendo, pero no si le falta lo que dice por qué.
    if not r.get("al_lado"):
        motivos.append("falta lo que acompaña a la corrida: " + ("; ".join(r.get("sin_observacion", [])) or "sin motivo anotado"))
    elif "perf" in r["al_lado"]:
        ms = perf.abrir(carpeta / "perf.json.gz")
        with gzip.open(carpeta / "nats-entero.log.gz", "rt", encoding="utf-8", errors="replace") as f:
            ps = leer_registro(f.read(), r["al_lado"]["perf"]["proceso_desde"])
        if not registro_completo(ps):
            motivos.append("el registro del recolector está incompleto")
        sin = sum(m.ns for m in ms if perf.problema(perf.limpia(m.pila), marca_de_nats)) / max(1, sum(m.ns for m in ms))
        cubiertos = perf.cobertura_por_tramo(ms, lecturas_de_nats(carpeta))
        x |= {"cobertura_pct": perf.cobertura(cubiertos), "sin_clasificar_pct": round(100 * sin, 2), "pasadas": len(ps), "hilos": sorted({p["hilos"] for p in ps} | ({leer_json(carpeta / "varz.json")["gomaxprocs"]} if (carpeta / "varz.json").exists() else set()))}
        if x["cobertura_pct"] is None or not perf.MINIMO <= x["cobertura_pct"] <= perf.MAXIMO:
            motivos.append(f"perf registró {x['cobertura_pct']} %")
        if x["sin_clasificar_pct"] > perf.SIN_CLASIFICAR:
            motivos.append(f"{x['sin_clasificar_pct']} % de perf sin nombre o sin pila")
        de_cada = {c["desde"]: c["pct"] for c in cubiertos}
        for t in ts:
            suyas = pasadas_en(ps, *t["uptime"])
            t |= {"cobertura_pct": de_cada.get(t["uptime"][0]), "recolector": recolector(perf.en_la_ventana(ms, *t["uptime"]), suyas), "limite": limite_actua(suyas)}
        quietos = [t for t in ts if t["clase"] in ("sano", "cuota llena sin efecto")]
        # Con 384 MiB no llega nunca a esa parte: se compara desde los mismos 150.
        alta = MEMORIA_ALTA * min(172, int(r["cambios"].get("NATS_GOMEMLIMIT", "172MiB").removesuffix("MiB")))
        altos = [t["recolector"]["total"] for t in quietos if t["rss_mib"] > alta and t["cobertura_pct"]]
        us = [t["testigo_us"] for t in quietos if t["testigo_us"]]
        for f in juntar(ts):
            a, b = f[0]["uptime"][0], f[-1]["uptime"][1]
            suyas, ns = pasadas_en(ps, a, b), sum(t["cpu_ns"] for t in f)
            m = perf.en_la_ventana(ms, a, b)
            y = {"de": f[0]["de"], "al": f[-1]["al"], "sin_salir_s": round(max(t["sin_salir_s"] for t in f), 2), "recolector": recolector(m, suyas), "limite": limite_actua(suyas), "rss_mib": round(f[-1]["rss_mib"], 1),
                 "recolector_sano": round(statistics.median(altos), 1) if len(altos) >= 3 else None, "testigo_us": perf.testigo_en(testigo, a, b), "testigo_sano_us": statistics.median(us) if us else None,
                 "cobertura_pct": round(100 * sum(z.ns for z in m) / ns, 1) if ns and all(t["cobertura_pct"] is not None for t in f) else None, "ciclo": donde_cae(segundos, r["carga"], f)}
            y["maquina_lenta"] = maquina_lenta(y["testigo_us"], us)
            y["tramos_sanos_tan_lentos"] = sum(u >= y["testigo_us"] for u in us) if y["testigo_us"] else None
            x["frenos"].append(y | {"dictamen": dictamen(y), "pico": hubo_pico(carpeta, f[0]["de"], f[-1]["al"])})
        x["memoria"] = memoria(ts, ps, ms, r["segundos"])
    return x | {"vale": not motivos, "motivos": motivos}


def lecturas_de_nats(carpeta: Path) -> list[tuple[float, int]]:
    with (carpeta / "cgroup.csv").open(encoding="utf-8") as f:
        return [(float(x["uptime"]), int(x["cpu_ns"])) for x in csv.DictReader(f) if x["contenedor"] == "nats"]


def hubo_pico(carpeta: Path, de: float, al: float) -> bool:
    with (carpeta / "notebook.csv").open(encoding="utf-8") as f:
        return any(float(x["cpu_total_pct"]) > PICO_PCT and de - PICO_CERCA_S <= float(x["segundo"]) <= al + PICO_CERCA_S for x in csv.DictReader(f))


# --- Qué memoria tendría que provocarlo ----------------------------------------------------------------------

def memoria(ts: list[dict], ps: list[dict], ms: list[perf.Muestra], dura: int) -> dict | None:
    """Lo que pide NATS y lo que cuesta cada pasada, desde el minuto 4. None si la corrida es más corta."""
    ts = [t for t in ts if t["de"] >= MINUTO_4]
    if not ts or len(ps) < 3:
        return None
    a, b = ts[0]["uptime"][0], ts[-1]["uptime"][1]
    i = [k for k, p in enumerate(ps) if k and a <= p["desde"] < b]
    if len(i) < 2:
        return None
    suyas = [ps[k] for k in i]
    gasto = recolector(perf.en_la_ventana(ms, a, b), suyas)["total"] / 100 * sum(t["cpu_ns"] for t in ts) / 1e9
    return {"viva_mb": max(p["viva_mb"] for p in suyas), "pide_mb_s": round(sum(ps[k]["antes_mb"] - ps[k - 1]["viva_mb"] for k in i) / (ps[i[-1]]["desde"] - ps[i[0] - 1]["desde"]), 2),
            "cpu_por_pasada_s": round(gasto / len(suyas), 4), "limite_en_pct": round(100 * sum(p["limite"] for p in suyas) / len(suyas), 1),
            "fuera_mb": round(max(0.0, statistics.median(t["rss_mib"] for t in ts) - statistics.median(p["objetivo_mb"] for p in suyas)), 1)}


def predecir(m: dict) -> dict[int, dict]:
    """Para cada GOMEMLIMIT, cuánta CPU gastaría el recolector, y si alcanza para frenar a NATS. Se guarda antes de probar ninguno."""
    out = {}
    for limite in GOMEMLIMITS:
        # Nunca hay más lugar que el que Go deja normalmente: otro tanto de lo que está vivo.
        lugar = min(limite - m["fuera_mb"] - m["viva_mb"], m["viva_mb"])
        cpu = m["pide_mb_s"] / lugar * m["cpu_por_pasada_s"] if lugar > 0 else None
        out[limite] = {"lugar_mb": round(lugar, 1), "cpu_del_recolector": round(cpu, 3) if cpu is not None else None, "se_frena": cpu is None or cpu >= CPU_DEL_FRENO}
    return out


# --- La conclusión -------------------------------------------------------------------------------------------

def fisher(a: int, n: int, b: int, m: int) -> float:
    """Probabilidad de ver a o más de n contra b de m, si las dos se frenaran igual de seguido. De un solo lado."""
    k = a + b
    return sum(math.comb(n, i) * math.comb(m, k - i) for i in range(a, min(n, k) + 1) if k - i <= m) / math.comb(n + m, k)


def _concluir(b: dict[str, list[dict]]) -> str:
    """b: las corridas de '192', '384' y, si hubo, 'baja'. Se miran de arriba hacia abajo y vale la primera que se cumpla."""
    con = {k: [[f["dictamen"] for f in x["frenos"]] for x in xs if x["frenos"]] for k, xs in b.items()}
    veces = {k: len(v) for k, v in con.items()}
    fue = lambda k: bool(con.get(k)) and all(d.startswith("recolector") for ds in con[k] for d in ds)
    n = len(b["192"])
    hay = lambda k: fisher(veces[k], len(b[k]), veces["384"], len(b["384"])) < 0.05
    if any(d == "no fue el recolector" for ds in con["192"] for d in ds):
        return "Descartada como única causa: con 192 MiB hubo un freno que no fue el recolector."
    if veces["384"] >= veces["192"] and veces["384"] >= (4 if n <= 15 else 5):
        return "No se sostiene: más memoria no lo evita."
    if fue("192") and hay("192"):
        return "Confirmada."
    if fue("192") and fue("baja") and hay("baja"):
        return "Muy apoyada, sin demostrar con 192 MiB."
    if not veces["192"] and fue("baja") and hay("baja"):
        return "La falta de memoria puede frenar a NATS. No se sabe si fue lo que pasó en la 004."
    return "No se concluye."


def concluir(bloques: list[dict[str, dict]]) -> dict:
    """Solo con los bloques completos. Se calcula también sin los frenos que coincidieron con un pico de la notebook: si cambia, no se concluye."""
    # La baja puede faltar en algunos: se abandona si NATS muere dos veces.
    memorias = sorted({m for x in bloques for m in x})
    b = {m: [x[m] for x in bloques if m in x] for m in memorias}
    cuenta = {m: {"corridas": len(xs), "con_freno": sum(bool(x["frenos"]) for x in xs), "fallas": sum(x["estado"] == "falla" for x in xs), "dictamenes": [f["dictamen"] for x in xs for f in x["frenos"]]} for m, xs in b.items()}
    if len(bloques) < 11:
        return {"conclusion": "No se compara: hay menos de 11 bloques completos.", "cuenta": cuenta}
    todos = _concluir(b)
    sin_picos = _concluir({m: [x | {"frenos": [f for f in x["frenos"] if not f["pico"]]} for x in xs] for m, xs in b.items()})
    return {"conclusion": todos if todos == sin_picos else f"No se concluye: depende de frenos que coincidieron con un pico de la notebook. Con todos: {todos} Sin esos: {sin_picos}", "cuenta": cuenta}
