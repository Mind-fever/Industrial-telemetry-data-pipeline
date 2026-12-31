"""Las reglas de docs/v2/003-capacidad-y-latencia, sin Docker: reciben el resumen de una corrida y deciden.

Están separadas de la medición para poder probarlas (test_reglas.py) y para que no cambien al ver los resultados.
"""

from __future__ import annotations

import statistics

ESCALONES = [600, 800, 1000, 1200, 1600, 2000, 2400]
ESCALON_BAJO = 300                  # solo si falla 600
ESPERAS = [100, 50, 20, 10]         # ms, de mayor a menor
ATRASO_MAXIMO_MS = 1000
REINTENTOS_MAXIMOS = 0.0001         # fracción de los eventos
RSS_AGOTADO = 0.85                  # del límite de memoria
FRENADO_MINIMO = 0.05               # de los períodos de CPU
CPU_NOTEBOOK = 85                   # %, mediana de un minuto; en una sola muestra, es un pico
CERCA_S = 10                        # de un pico al comienzo del atraso
OBJETIVO_P95_MS = 50
TOPE_CPU = 0.05                     # núcleos de más que con 100 ms
CONTROL_MEDIA_MS = (60, 75)         # 100 ms a 60 ev/s, como en A13
REPARTO_COPIAS = (0.40, 0.60)

# Límites de la tesis: núcleos y MiB.
LIMITES = {"nats": (0.5, 192), "influxdb": (0.5, 352), "nucleo": (0.25, 32), "persistencia": (0.25, 32),
           "adaptador-modbus": (0.25, 32), "adaptador-mqtt": (0.25, 32)}
PRESUPUESTO = (3.0, 1184)


def mediana(muestras: list[tuple[float, float]], desde: float, hasta: float) -> float | None:
    """Mediana de las muestras (segundo, valor) de un tramo; None si no hay ninguna."""
    valores = [v for t, v in muestras if desde <= t < hasta]
    return statistics.median(valores) if valores else None


# --- Una corrida ---------------------------------------------------------------------------------------------

def perdidas(r: dict) -> list[str]:
    """Eventos que faltan, sobran o cambiaron. En las corridas con adaptadores, contadores que no coinciden."""
    p = [f"{r[c]} {c.replace('_', ' ')}" for c in ("faltan", "sobran", "valor_distinto") if r.get(c)]
    if (r.get("generador") or {}).get("rechazadas"):
        p.append(f"{r['generador']['rechazadas']} rechazadas")
    return p + r.get("contadores_distintos", [])


def fallas(r: dict) -> list[str]:
    """Por qué una corrida no se sostiene. Vacía si se sostiene."""
    f = perdidas(r)
    g = r.get("generador")
    if g:
        if g["atraso_max_ms"] > ATRASO_MAXIMO_MS:
            f.append(f"el generador se atrasó {g['atraso_max_ms'] / 1000:.1f} s".replace(".", ","))
        if g["reintentos"] > REINTENTOS_MAXIMOS * g["enviados"]:
            f.append(f"{g['reintentos']} reintentos en {g['enviados']} eventos")
        antes, despues = r.get("cola_segundo_minuto"), r.get("cola_ultimo_minuto")
        if antes is not None and despues is not None and despues - antes > r["carga"]:
            f.append(f"la cola creció de {antes:.0f} a {despues:.0f}")
    if r.get("cola_vacia_al_final") is False:
        f.append("la cola no se vació después de la carga")
    if r.get("tipo") == "corte" and r.get("recuperacion_s") is None:
        f.append("no se puso al día en 10 min después del corte")
    if r.get("generador_termino") is False:
        f.append("el generador no pudo terminar")
    for nombre, c in r["contenedores"].items():
        if c.get("sin_memoria"):
            f.append(f"{nombre} se quedó sin memoria")
        if c.get("reinicios") or c.get("detenido"):
            f.append(f"{nombre} se reinició o se detuvo")
    return f


def estado(r: dict) -> tuple[str, list[str]]:
    """'sostiene', 'falla' o 'no vale', con los motivos."""
    g = r.get("generador") or {}
    if g.get("causa_del_atraso") == "generador":
        return "no vale", ["el generador se atrasó con lugares libres: el límite es suyo"]
    f = fallas(r)
    if f:
        return "falla", f
    sin = list(r.get("sin_observacion", []))
    partes = r.get("reparto_copias")
    if partes and not all(REPARTO_COPIAS[0] <= p <= REPARTO_COPIAS[1] for p in partes):
        sin.append("las copias no se repartieron las lecturas: " + ", ".join(f"{p:.0%}" for p in partes))
    return ("no vale", sin) if sin else ("sostiene", [])


def limite_de_notebook(r: dict) -> list[str]:
    """Motivos para pensar que el límite pudo ser de la notebook."""
    # La frecuencia se guarda y se informa, pero no decide: varía entre minutos con la misma carga.
    altos = [x for x in r["notebook"]["cpu_por_minuto"] if x is not None and x > CPU_NOTEBOOK]
    return [f"CPU total de la notebook en {max(altos):.0f} %"] if altos else []


def coincide_con_pico(r: dict, atrasos: list[tuple[float, float]], cpu: list[tuple[float, float]]) -> bool:
    """La corrida falló solo por atraso, y hubo un pico de la notebook cerca del comienzo de cada atraso de más de 1 s.

    atrasos: (segundo, ms) del generador; cpu: (segundo, %) de la notebook.
    """
    if (r.get("generador") or {}).get("atraso_max_ms", 0) <= ATRASO_MAXIMO_MS or len(fallas(r)) != 1:
        return False
    comienzos, anterior = [], None
    for s in sorted(s for s, ms in atrasos if ms > ATRASO_MAXIMO_MS):
        if anterior is None or s - anterior > CERCA_S:
            comienzos.append(s)
        anterior = s
    picos = [s for s, pct in cpu if pct > CPU_NOTEBOOK]
    return bool(comienzos) and all(any(abs(p - c) <= CERCA_S for p in picos) for c in comienzos)


def recurso_agotado(r: dict) -> tuple[str, str] | None:
    """(servicio, 'memoria' o 'cpu') de una corrida que falló, o None si no se identifica."""
    c = r["contenedores"]
    memoria = {n: x["rss_max_mib"] / x["limite_mib"] for n, x in c.items() if x.get("rss_max_mib") is not None}
    llenos = [n for n in c if c[n].get("sin_memoria") or memoria.get(n, 0) >= RSS_AGOTADO]
    if llenos:
        # Quien murió por falta de memoria va primero, aunque la última muestra fuera más baja.
        return max(llenos, key=lambda n: (bool(c[n].get("sin_memoria")), memoria.get(n, 0))), "memoria"
    frenado = {n: x["frenado"] for n, x in c.items() if x.get("frenado") is not None}
    if frenado and max(frenado.values()) >= FRENADO_MINIMO:
        return max(frenado, key=frenado.get), "cpu"
    return None


def duplicar(servicio: str, recurso: str) -> dict[str, str]:
    """Variables de docker-compose.reparto.yml para duplicar un solo límite, dentro del presupuesto."""
    cpu, mem = LIMITES[servicio]
    i = 0 if recurso == "cpu" else 1
    total = sum(x[i] for x in LIMITES.values()) + LIMITES[servicio][i]
    if total > PRESUPUESTO[i]:
        raise ValueError(f"duplicar {recurso} de {servicio} se pasa del presupuesto: {total} de {PRESUPUESTO[i]}")
    v = servicio.upper().replace("-", "_")
    if recurso == "cpu":
        return {f"{v}_CPU": str(2 * cpu)}
    return {f"{v}_MEMORIA": f"{2 * mem}m", f"{v}_GOMEMLIMIT": f"{int(2 * mem * 0.9)}MiB"}


# --- Latencia ------------------------------------------------------------------------------------------------

TRAMOS = ("total", "lectura_a_cola", "cola_a_cierre", "cierre_a_204")


def restar(antes: dict, despues: dict) -> dict:
    """Histograma de lo que pasó entre dos lecturas de GET /latencias, por fuente y tramo."""
    out = {}
    for fuente, d in despues.items():
        out[fuente] = {}
        for tramo in TRAMOS:
            a = antes.get(fuente, {}).get(tramo, {"casillas_1ms": [], "mayores": 0, "negativas": 0, "suma_ms": 0})
            casillas = list(d[tramo]["casillas_1ms"])
            for i, n in enumerate(a["casillas_1ms"]):
                casillas[i] -= n
            h = {"casillas_1ms": casillas} | {k: d[tramo][k] - a[k] for k in ("mayores", "negativas", "suma_ms")}
            if min([0, *casillas, h["mayores"], h["negativas"]]) < 0:
                raise ValueError(f"{fuente}: los contadores bajaron; la persistencia se reinició")
            out[fuente][tramo] = h
    return out


def juntar(hs: list[dict]) -> dict:
    casillas = [0] * max((len(h["casillas_1ms"]) for h in hs), default=0)
    for h in hs:
        for i, n in enumerate(h["casillas_1ms"]):
            casillas[i] += n
    return {"casillas_1ms": casillas} | {k: sum(h[k] for h in hs) for k in ("mayores", "negativas", "suma_ms")}


def percentil(h: dict, p: float) -> float:
    """Cota superior en ms: con casillas de 1 ms, el percentil es menor que este valor. inf si pasó de 2 s."""
    n = sum(h["casillas_1ms"]) + h["mayores"]
    falta = -(-n * round(p * 100) // 100)  # rango más cercano, sin pasar por float
    for i, c in enumerate(h["casillas_1ms"]):
        falta -= c
        if falta <= 0:
            return i + 1
    return float("inf")


def resumir_latencia(diferencia: dict) -> dict:
    """media, p50, p95 y p99 por fuente y tramo, más 'todas' si hay varias fuentes."""
    fuentes = dict(diferencia)
    if len(fuentes) > 1:
        fuentes["todas"] = {t: juntar([f[t] for f in diferencia.values()]) for t in TRAMOS}
    out = {}
    for fuente, tramos in fuentes.items():
        out[fuente] = {}
        for t, h in tramos.items():
            n = sum(h["casillas_1ms"]) + h["mayores"]
            out[fuente][t] = {"eventos": n, "negativas": h["negativas"]} | ({
                "media": round(h["suma_ms"] / n, 2), "p50": percentil(h, 0.50), "p95": percentil(h, 0.95), "p99": percentil(h, 0.99)} if n else {})
    return out


def llega_al_objetivo(r: dict) -> bool:
    """p95 del total menor a 50 ms en todas las fuentes de la corrida."""
    lat = r.get("latencia") or {}
    return bool(lat) and all(f["total"].get("p95", float("inf")) <= OBJETIVO_P95_MS for f in lat.values())


def elegir(corridas: dict[tuple[str, int], dict]) -> tuple[int, dict[int, list[str]]]:
    """La espera más alta que cumple en las dos cargas. corridas: {(carga, espera): resumen}. Si ninguna, 100."""
    motivos: dict[int, list[str]] = {}
    for espera in ESPERAS:
        m = []
        for carga in ("adaptadores", "generador"):
            r, base = corridas[carga, espera], corridas[carga, 100]
            m += [f"{carga}: {x}" for x in estado(r)[1]]
            if not llega_al_objetivo(r):
                m.append(f"{carga}: p95 de 50 ms o más")
            if r["cpu_total"] - base["cpu_total"] > TOPE_CPU:
                m.append(f"{carga}: {r['cpu_total'] - base['cpu_total']:.3f} núcleos más que con 100 ms")
        motivos[espera] = m
        if not m:
            return espera, motivos
    return 100, motivos
