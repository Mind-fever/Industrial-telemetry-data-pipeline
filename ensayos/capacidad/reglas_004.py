"""Las reglas de docs/v2/004, sin Docker: reciben resúmenes de corridas y deciden. Lo que no cambió sale de reglas.py."""

from __future__ import annotations

import json
import math
import statistics
from pathlib import Path

import reglas

# --- Pregunta 1
LUGARES = 256
CARGAS_DEL_GENERADOR = [6000, 4800, 3600]
DEMORAS_MS = [0, 30]
MARGEN = 1.25                       # el generador tiene que poder con un 25 % más que la carga del ensayo
ATRASO_GENERADOR_MS = 100           # desde DESCARTE_S; antes, hasta reglas.ATRASO_MAXIMO_MS
DESCARTE_S = 20                     # el arranque: lo mismo que ensayo.correr deja afuera de la latencia y la CPU
REGLA_ANTERIOR = "generador-regla-anterior"  # la comprobación que motivó el cambio de regla: no la cuentan la cola ni el informe
CPU_GENERADOR = 50                  # % de la notebook, mediana de cada minuto
ESCALONES = [2400, 2800, 3200, 4000, 4800]
BASE = {"NUCLEO_CPU": "0.5"}        # lo que sostuvo 2.400 en la 003
PICOS_MAXIMOS = 3                   # con el tercero, el límite es de la notebook
TOPE_S = 5 * 3600
CUOTA_LLENA = 0.95

# --- Pregunta 2
CARGA_UNO, CARGA_DOS = 600, 2400
COMO_LA_003 = [("0.25", 1600), ("0.25", 2400), ("0.5", 1600), ("0.5", 2400)]
CON_Y_SIN = [("0.5", 2400), ("1.0", CARGA_UNO), ("1.0", CARGA_DOS)]
ALTERA = 0.05
PERFIL_COMPLETO = 0.90
CRECE_EN_PROPORCION = 3.6           # veces, de 600 a 2.400 ev/s
CORREGIBLE = 0.10

# --- Pregunta 3
MAS_LENTO_S = 5


def pct(x: float) -> str:
    return f"{100 * x:.1f} %".replace(".", ",")


# --- Si una corrida vale -------------------------------------------------------------------------------------

def ultima_linea(archivo: Path) -> str:
    return (archivo.read_text(encoding="utf-8").strip().splitlines() or ["sin detalle"])[-1]


def con_energia(r: dict, carpeta: Path) -> dict:
    """La corrida, que no vale si la PC la terminó a batería o si no se sabe."""
    try:
        despues = json.loads((carpeta / "energia.json").read_text(encoding="utf-8"))["despues"]
    except (OSError, ValueError, KeyError):
        despues = None
    if despues == "Online":
        return r
    motivo = "la PC terminó la corrida a batería" if despues == "Offline" else "sin observación de la energía al terminar"
    return r | {"estado": "no vale", "motivos": [motivo, *r.get("motivos", [])]}


def faltan_para_la_cpu(r: dict, con_perfil: bool) -> list[str]:
    """Lo que la pregunta 2 necesita de cada corrida, también de una que falló."""
    f = []
    if r["contenedores"].get("nucleo", {}).get("cpu_nucleos") is None:
        f.append("falta la CPU del núcleo")
    if not r.get("latencia") or any("p95" not in x["total"] for x in r["latencia"].values()):
        f.append("falta la latencia")
    if con_perfil and (not r.get("perfil") or None in r["perfil"].values()):
        f.append("falta el perfil completo")
    return f


# --- El generador --------------------------------------------------------------------------------------------

def atrasos_del_generador(r: dict, carpeta: Path, descarte: int = DESCARTE_S) -> tuple[float, float] | None:
    """El mayor atraso, en ms, del arranque y del resto. None si falta el registro por segundo o no están todos los segundos."""
    try:
        lineas = [json.loads(x) for x in (carpeta / "generador.jsonl").read_text(encoding="utf-8").splitlines()]
        ms = {x["segundo"]: x["atraso_max_ms"] for x in lineas if "segundo" in x}
    except (OSError, ValueError, KeyError):
        return None
    if not set(range(r["segundos"])) <= ms.keys():
        return None
    return max(v for s, v in ms.items() if s < descarte), max(v for s, v in ms.items() if s >= descarte)


def problemas_del_generador(r: dict, carpeta: Path, descarte: int = DESCARTE_S) -> list[str]:
    g = r.get("generador")
    if not g or not r.get("generador_termino"):
        return ["el generador no terminó"]
    p = []
    atrasos = atrasos_del_generador(r, carpeta, descarte)
    if atrasos is None:
        p.append("el registro por segundo está incompleto")
    else:
        for ms, tope, cuando in ((atrasos[0], reglas.ATRASO_MAXIMO_MS, "antes del"), (atrasos[1], ATRASO_GENERADOR_MS, "desde el")):
            if ms > tope:
                p.append(f"se atrasó {ms:.0f} ms {cuando} segundo {descarte}")
    if g["reintentos"] or g["rechazadas"]:
        p.append(f"{g['reintentos']} reintentos y {g['rechazadas']} rechazadas")
    if g["enviados"] != g["previstos"]:
        p.append(f"mandó {g['enviados']} de {g['previstos']}")
    cpu = r["notebook"]["cpu_por_minuto"]
    if not cpu or None in cpu:
        p.append("sin observación de la CPU de la notebook")
    elif max(cpu) > CPU_GENERADOR:
        p.append(f"CPU de la notebook en {max(cpu):.0f} %")
    return p


# --- Un escalón ----------------------------------------------------------------------------------------------

def clase(r: dict, pico: bool) -> str:
    """'sostiene', 'falla', 'pico' (no cuenta) o 'notebook' (el límite es de la PC)."""
    if r["estado"] == "sostiene":
        return "sostiene"
    if reglas.limite_de_notebook(r):
        return "notebook"
    return "pico" if pico else "falla"


# --- La causa ------------------------------------------------------------------------------------------------

def limites(cambios: dict[str, str]) -> dict[str, tuple[float, float]]:
    out = {}
    for n, (cpu, mem) in reglas.LIMITES.items():
        v = n.upper().replace("-", "_")
        out[n] = float(cambios.get(f"{v}_CPU", cpu)), float(cambios.get(f"{v}_MEMORIA", f"{mem}m").removesuffix("m"))
    return out


def duplicar(cambios: dict[str, str], servicio: str, recurso: str) -> dict[str, str]:
    """Los cambios que ya había, más el doble de un solo límite, dentro del presupuesto de la 003."""
    hoy, i = limites(cambios), 0 if recurso == "cpu" else 1
    if sum(x[i] for x in hoy.values()) + hoy[servicio][i] > reglas.PRESUPUESTO[i]:
        raise ValueError(f"duplicar {recurso} de {servicio} se pasa del presupuesto")
    v, doble = servicio.upper().replace("-", "_"), 2 * hoy[servicio][i]
    if recurso == "cpu":
        return cambios | {f"{v}_CPU": str(doble)}
    return cambios | {f"{v}_MEMORIA": f"{doble:.0f}m", f"{v}_GOMEMLIMIT": f"{int(0.9 * doble)}MiB"}


def _tramos(r: dict) -> tuple[float, float] | None:
    """Demora media hasta la cola, y desde la cola hasta la respuesta de la base."""
    lat = next(iter((r.get("latencia") or {}).values()), None)
    if not lat or any("media" not in lat[t] for t in ("lectura_a_cola", "cola_a_cierre", "cierre_a_204")):
        return None
    return lat["lectura_a_cola"]["media"], lat["cola_a_cierre"]["media"] + lat["cierre_a_204"]["media"]


def sospechosos(fallas: list[dict], anterior: dict | None) -> list[tuple[str, str]]:
    """Primero la memoria al 85 % o agotada; después la CPU al 95 % de la cuota, según dónde creció la demora. Como máximo dos."""
    memoria: dict[str, tuple[bool, float]] = {}
    cpu: set[str] = set()
    for r in fallas:
        for n, c in r["contenedores"].items():
            uso = (c.get("rss_max_mib") or 0) / c["limite_mib"]
            if c.get("sin_memoria") or uso >= reglas.RSS_AGOTADO:
                memoria[n] = max(memoria.get(n, (False, 0.0)), (bool(c.get("sin_memoria")), uso))
            if (c.get("cpu_nucleos") or 0) >= CUOTA_LLENA * c["limite_cpu"]:
                cpu.add(n)
    antes = _tramos(anterior) if anterior else None
    ahora = [t for t in map(_tramos, fallas) if t]
    # Sin con qué comparar, se empieza por el principio del camino.
    hasta_la_cola = not (antes and ahora) or max(t[0] for t in ahora) - antes[0] >= max(t[1] for t in ahora) - antes[1]
    orden = ["nucleo", "nats", "persistencia", "influxdb"] if hasta_la_cola else ["persistencia", "influxdb", "nucleo", "nats"]
    return ([(n, "memoria") for n in sorted(memoria, key=memoria.get, reverse=True)] + [(n, "cpu") for n in orden if n in cpu])[:2]


# --- El perfil -----------------------------------------------------------------------------------------------

def cuota(r: dict) -> float:
    c = r["contenedores"]["nucleo"]
    return c["cpu_nucleos"] / c["limite_cpu"]


def cuota_fuera_del_perfil(r: dict) -> float:
    return r["perfil"]["nucleo_fuera"] / r["contenedores"]["nucleo"]["limite_cpu"]


def _p95(r: dict) -> float:
    return next(iter(r["latencia"].values()))["total"]["p95"]


def _cpu(r: dict) -> float:
    return r["contenedores"]["nucleo"]["cpu_nucleos"]


def _dif(con: list[float], sin: list[float]) -> float:
    if not all(map(math.isfinite, con)):  # un p95 de más de 2 s no tiene valor: cuenta como que subió
        return math.inf
    return round(statistics.mean(con) / statistics.mean(sin) - 1, 4)


def concluir_perfil(con: dict[tuple[str, int], list[dict]], sin: dict[tuple[str, int], list[dict]]) -> dict:
    """con y sin: las corridas de cada (cuota, carga). Cada una con perfil trae 'gasto', lo que devuelve perfil.resumir.

    No se llama 'reparto' porque esa clave ya está en todas las corridas: dice cómo se reparten las peticiones entre copias."""
    nombre = lambda c: f"{c[0]} CPU, {c[1]} ev/s"
    todas = {c: con.get(c, []) + sin.get(c, []) for c in sorted({*con, *sin})}
    llena = {c: any(cuota(r) >= CUOTA_LLENA for r in rs) for c, rs in todas.items()}

    no_repiten = [nombre(c) for c in COMO_LA_003 if any(cuota_fuera_del_perfil(r) < CUOTA_LLENA for r in con.get(c, []))]
    incompleto = lambda r: r["gasto"]["cpu_nucleos"] < PERFIL_COMPLETO * r["perfil"]["nucleo_durante"]
    incompletos = [r["nombre"] for rs in con.values() for r in rs if incompleto(r)]

    altera = {}
    for c in (c for c in CON_Y_SIN if c in con):
        x = {"p95": _dif([_p95(r) for r in con[c]], [_p95(r) for r in sin[c]])}
        if not llena[c]:
            x["cpu"] = _dif([_cpu(r) for r in con[c]], [_cpu(r) for r in sin[c]])
        altera[nombre(c)] = x | {"mas_del_5": any(abs(v) > ALTERA for v in x.values())}

    grupos = {}
    for c, rs in con.items():
        partes = {g: [r["gasto"]["grupos"][g]["parte"] for r in rs] for g in rs[0]["gasto"]["grupos"]}
        primeros = {max(partes, key=lambda g: partes[g][i]) for i in range(len(rs))}
        grupos[nombre(c)] = {"principal": primeros.pop() if len(primeros) == 1 else None, "partes": partes}

    # Una corrida que falló pudo recibir menos carga que la pedida: dividir por la pedida daría un costo falso.
    sostenida = {c: all(r["estado"] == "sostiene" for r in rs) for c, rs in todas.items()}
    costo = {nombre(c): [round(1e6 * _cpu(r) / c[1], 1) for r in sin.get(c) or con[c]] for c in todas if not llena[c] and sostenida[c]}
    sin_costo = {nombre(c): ["la cuota se llenó"] * llena[c] + ["alguna corrida falló"] * (not sostenida[c]) for c in todas if llena[c] or not sostenida[c]}

    uno, dos = ("1.0", CARGA_UNO), ("1.0", CARGA_DOS)
    crece = None
    if uno in con and dos in con and not any(llena[c] or not sostenida[c] for c in (uno, dos)):
        a, b = (statistics.mean(_cpu(r) for r in sin[c]) for c in (uno, dos))
        nucleos = lambda c, g: statistics.mean(r["gasto"]["grupos"][g]["nucleos"] for r in con[c])
        crece = {"nucleos_a_600": round(a, 4), "nucleos_a_2400": round(b, 4), "veces": round(b / a, 2), "en_proporcion": b / a >= CRECE_EN_PROPORCION,
                 "por_grupo": {g: [round(nucleos(uno, g), 4), round(nucleos(dos, g), 4)] for g in con[uno][0]["gasto"]["grupos"]}}

    # Una combinación que no está no decide: le faltan sus perfiles, no es que haya llenado la cuota.
    decide = None if dos not in con else CARGA_DOS if not llena[dos] else CARGA_UNO if uno in con and not llena[uno] else None
    candidatos = {}
    if decide and not any(map(incompleto, con["1.0", decide])):
        rs = [r["gasto"] for r in con["1.0", decide]]
        for clave, partes in [*((f"grupo {g}", [x["grupos"][g]["parte"] for x in rs]) for g in rs[0]["grupos"]),
                              *((f, [x["propias"].get(f, 0) for x in rs]) for f in rs[0]["propias"])]:
            if min(partes) >= CORREGIBLE:
                candidatos[clave] = partes
    return {"corridas": {nombre(c): [{"nombre": r["nombre"], "con_perfil": "gasto" in r, "estado": r["estado"], "motivos": r["motivos"]} for r in rs] for c, rs in todas.items()},
            "cuota": {nombre(c): [round(cuota(r), 4) for r in rs] for c, rs in todas.items()}, "no_repiten_la_003": no_repiten,
            "explica_la_003": all(c in con for c in COMO_LA_003) and not no_repiten and not any(incompleto(r) for c in COMO_LA_003 for r in con[c]), "perfiles_incompletos": incompletos, "altera": altera, "grupos": grupos,
            "us_por_evento": costo, "sin_us_por_evento": sin_costo, "de_600_a_2400": crece, "carga_que_decide": decide, "candidatos": candidatos}


def concluir_correccion(antes: dict[tuple[str, int], list[dict]], despues: dict[tuple[str, int], list[dict]], decide: int) -> dict:
    """Si el cambio se queda. antes y despues: las corridas de ('1.0', decide) y de ('0.5', 2400).

    motivos son los que lo revierten; avisos, lo que se informa y no se usa a favor ni en contra."""
    m, avisos, donde, baja = [], [], ("1.0", decide), None
    fallaron = lambda rs: [f"{r['nombre']} ({'; '.join(r['motivos'])})" for r in rs if r["estado"] != "sostiene"]
    malas = fallaron(antes[donde] + despues[donde])
    if malas:
        m.append(f"no se puede comparar, porque en la carga que decide falló {', '.join(malas)}")
    else:
        if any(cuota(r) >= CUOTA_LLENA for r in antes[donde] + despues[donde]):
            m.append("la cuota se llenó en la carga que decide: no se puede comparar")
        a, d = [_cpu(r) for r in antes[donde]], [_cpu(r) for r in despues[donde]]
        baja = round(-_dif(d, a), 4)
        if baja < CORREGIBLE:
            m.append(f"la CPU por evento bajó {pct(baja)}, menos del 10 %")
        if max(d) > min(a):
            m.append("alguna corrida de después gastó más que alguna de antes")
    for c in antes:
        if c != donde:
            malas_antes, malas_despues = fallaron(antes[c]), fallaron(despues[c])
            if malas_antes:
                avisos.append(f"con {c[0]} de CPU a {c[1]} ev/s no se compara: falló {', '.join(malas_antes + malas_despues)}")
                # Una pérdida revierte siempre. En los demás casos ya lo hace, porque una corrida con pérdidas es una que falló.
                perdieron = [f"{r['nombre']} ({'; '.join(reglas.perdidas(r))})" for r in despues[c] if reglas.perdidas(r)]
                if perdieron:
                    m.append(f"hubo pérdidas después del cambio: {', '.join(perdieron)}")
                continue
            if malas_despues:
                m.append(f"con {c[0]} de CPU a {c[1]} ev/s falló {', '.join(malas_despues)}, y antes ninguna")
                continue
        elif malas:
            continue
        sube = _dif([_p95(r) for r in despues[c]], [_p95(r) for r in antes[c]])
        if sube > ALTERA:
            m.append(f"el p95 subió {pct(sube)} con {c[0]} de CPU a {c[1]} ev/s")
    # Una corrida que falló pudo recibir menos carga que la pedida: su costo por evento no se calcula.
    us = lambda rs: [round(1e6 * _cpu(r) / decide, 1) if r["estado"] == "sostiene" else None for r in rs]
    return {"se_queda": not m, "motivos": m, "avisos": avisos, "carga": decide, "us_antes": us(antes[donde]), "us_despues": us(despues[donde]), "baja": baja}


# --- El corte ------------------------------------------------------------------------------------------------

def concluir_corte(corridas: dict[int, list[dict]]) -> dict:
    """corridas: {100: [...], 20: [...]}, tres de cada una."""
    fila = lambda r: {k: r.get(k) for k in ("nombre", "estado", "motivos", "esperados", "faltan", "valor_distinto", "sobran", "reentregas",
                                            "corte_s", "cola_al_volver", "recuperacion_s", "cpu_por_fase")}
    m = []
    tope = max((r["recuperacion_s"] for r in corridas[100] if r["recuperacion_s"] is not None), default=None)
    for r in corridas[20]:
        if reglas.fallas(r):
            m.append(f"{r['nombre']}: {'; '.join(reglas.fallas(r))}")
        elif tope is None:
            m.append("ninguna corrida de 100 ms se puso al día: no hay con qué comparar")
        elif r["recuperacion_s"] > tope + MAS_LENTO_S:
            m.append(f"{r['nombre']}: tardó {r['recuperacion_s']} s en ponerse al día y la peor de 100 ms, {tope} s")
    antes = {e: [r["cpu_por_fase"]["antes"]["total"] for r in rs] for e, rs in corridas.items()}
    suma = None if None in antes[100] + antes[20] else round(statistics.mean(antes[20]) - statistics.mean(antes[100]), 4)
    return {"aguanta": not m, "motivos": m, "cpu_de_mas_antes_del_corte": suma, "proponer_el_cambio": not m and suma is not None and suma <= reglas.TOPE_CPU,
            "corridas": [fila(r) for e in (100, 20) for r in corridas[e]]}
