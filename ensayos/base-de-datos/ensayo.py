"""Una corrida de una condición de docs/v2/002-base-de-datos/spec.md.

    python ensayo.py --base timescale --condicion 1 --corrida 1
    python ensayo.py --base influx --condicion 2 --corrida 1
    python ensayo.py --base timescale --condicion 1 --corrida 0 --corta    (prueba del script, no cuenta)

Construye las imágenes, levanta el sistema con volúmenes nuevos, mide, compara la base con lo esperado y borra todo.
Deja resumen.json, cola.csv, recursos.csv y los logs en resultados/<base>-c<condicion>-r<corrida>/.

Después de las corridas del 28/12/2026 se adaptó al generador de la etapa 3, que escribe además una línea por segundo.
Las condiciones y lo que se compara no cambiaron.
"""

from __future__ import annotations

import argparse
import csv
import io
import json
import os
import random
import re
import statistics
import subprocess
import threading
import time
import urllib.parse
import urllib.request
from datetime import datetime, timedelta, timezone
from pathlib import Path

import psycopg

AQUI = Path(__file__).resolve().parent
TESIS = AQUI.parents[1]
PROYECTO = "ensayo-bases"
ADMIN = "postgresql://postgres:postgres@127.0.0.1:35432/telemetria"
INFLUX = "http://127.0.0.1:38086"
VARIABLES = [("temperatura", "°C"), ("velocidad", "rad/s"), ("presion", "kPa")]
TOLERANCIA_COLA = 600        # condición 1
ATRASO_MAXIMO_MS = 5000      # condición 1: si no, la corrida no vale
AL_DIA = 60                  # condición 2: mensajes en cola
LIMITE_RECUPERACION = 600    # condición 2: segundos
LIMITE_P95 = 1.0             # condición 3: segundos
UN_DIA = timedelta(days=1)
INICIO_30_DIAS = datetime(2026, 11, 1, tzinfo=timezone.utc)

# La misma consulta que usa la herramienta de telemetría del agente (tools.py).
RESUMEN_SQL = """
select count(*) as cantidad, min(valor) as minimo, max(valor) as maximo,
       round(avg(valor)::numeric, 6) as promedio,
       min(unidad) as unidad, max(unidad) as otra_unidad, array_agg(distinct fuente) as fuentes
from telemetria.mediciones where activo = %s and variable = %s and hora >= %s and hora < %s and ts_ns >= %s and ts_ns < %s"""


class Sistema:
    def __init__(self, base: str, salida: Path, entorno: dict[str, str] | None = None):
        self.base, self.salida = base, salida
        archivos = ["docker-compose.yml"] + (["docker-compose.v2.yml"] if base == "timescale" else []) + ["docker-compose.ensayo.yml"]
        self.cmd = ["docker", "compose", "-p", PROYECTO, *sum((["-f", a] for a in archivos), [])]
        self.env = {**os.environ, "COMPOSE_PARALLEL_LIMIT": "1", "TIMESCALE_PUERTO": "35432",
                    "MAPEOS_ENSAYO": "./ensayos/base-de-datos/mapeos", "NUCLEO_IMAGEN": f"{PROYECTO}-nucleo", **(entorno or {})}
        self.servicio = "timescaledb" if base == "timescale" else "influxdb"
        self.contenedor = f"{PROYECTO}-{self.servicio}-1"

    def compose(self, *args: str) -> str:
        r = subprocess.run([*self.cmd, "--profile", "ensayo", *args], cwd=TESIS, env=self.env, capture_output=True,
                           text=True, encoding="utf-8")
        if r.returncode:
            raise RuntimeError(f"compose {' '.join(args)}: {r.stderr[-1500:]}")
        return r.stdout

    def levantar(self, *servicios: str) -> None:
        self.compose("down", "-v", "--remove-orphans")
        self.compose("up", "-d", "--no-build", "--wait", *servicios)

    def cola(self) -> int:
        url = "http://127.0.0.1:38222/jsz?streams=1"
        datos = json.load(urllib.request.urlopen(url, timeout=5))
        return next(s["state"]["messages"] for s in datos["account_details"][0]["stream_detail"] if s["name"] == "TELEMETRIA")

    def generador(self) -> list[dict]:
        """El arranque y, cuando terminó, el resumen. Las líneas por segundo y por reintento no se usan acá."""
        lineas = [json.loads(x) for x in self.compose("logs", "--no-log-prefix", "generador").splitlines() if x.startswith("{")]
        return [x for x in lineas if "inicio_ns" in x or "enviados" in x]


class Observador(threading.Thread):
    """Anota la cola cada 2 s y los recursos cada 15 s, en segundos desde que empezó la carga."""

    def __init__(self, s: Sistema):
        super().__init__(daemon=True)
        self.s, self.t0, self.fin = s, time.monotonic(), threading.Event()
        self.cola: list[tuple[float, int]] = []
        self.recursos: list[list[str]] = []

    def run(self) -> None:
        proximo = 0.0
        while not self.fin.wait(2):
            t = time.monotonic() - self.t0
            try:
                self.cola.append((round(t, 1), self.s.cola()))
            except Exception as exc:  # una muestra perdida no invalida la corrida, pero queda a la vista
                print(f"  muestra de cola perdida a los {t:.0f} s: {exc}")
            if t >= proximo:
                proximo = t + 15
                r = subprocess.run(["docker", "stats", "--no-stream", "--format", "{{.Name}},{{.CPUPerc}},{{.MemUsage}}"],
                                   capture_output=True, text=True)
                self.recursos += [[f"{t:.0f}", *x.split(",")] for x in r.stdout.splitlines() if x.startswith(PROYECTO) and "--" not in x]

    def cerrar(self) -> None:
        self.fin.set()
        self.join()
        for nombre, cabecera, filas in (("cola.csv", ["segundo", "mensajes"], self.cola),
                                        ("recursos.csv", ["segundo", "contenedor", "cpu", "memoria"], self.recursos)):
            with (self.s.salida / nombre).open("w", newline="", encoding="utf-8") as f:
                csv.writer(f).writerows([cabecera, *filas])


def escribir_mapeo(series: int) -> None:
    lineas = ["fuente: carga-01", "entradas:"]
    for i in range(series):
        variable, unidad = VARIABLES[i % 3]
        lineas.append(f'  - {{origen: "s-{i}", activo: carga-{i // 3 + 1}, variable: {variable}, unidad: "{unidad}", factor: 1, desplazamiento: 0}}')
    (AQUI / "mapeos").mkdir(exist_ok=True)
    (AQUI / "mapeos" / "carga-01.yaml").write_text("\n".join(lineas) + "\n", encoding="utf-8")


def esperado(g: dict) -> dict[tuple, float]:
    """Lo que tiene que haber en la base: la misma cuenta que hace el generador."""
    inicio, n = int(g["inicio_ns"]), g["series"]
    return {(f"carga-{i // 3 + 1}", VARIABLES[i % 3][0], inicio + k * 10**9 + i * 10**9 // n): i + (k % 1000) / 1024
            for k in range(g["segundos"]) for i in range(n)}


def influx(consulta: str, csv_: bool = False) -> str:
    pedido = urllib.request.Request(f"{INFLUX}/query?" + urllib.parse.urlencode(
        {"db": "middleware", "q": consulta, "epoch": "ns", "chunked": "true"}), headers={"Accept": "application/csv"} if csv_ else {})
    return urllib.request.urlopen(pedido, timeout=120).read().decode()


def guardado(base: str, series: int) -> dict[tuple, float]:
    if base == "timescale":
        with psycopg.connect(ADMIN) as c:
            filas = c.execute("select activo, variable, ts_ns, valor from telemetria.mediciones where fuente = 'carga-01'").fetchall()
        assert len({f[:3] for f in filas}) == len(filas), "identidades repetidas"
        return {f[:3]: f[3] for f in filas}
    out = {}
    for a in range(1, (series + 2) // 3 + 1):
        texto = influx(f"select valor, variable from telemetria where activo = 'carga-{a}'", csv_=True)
        for fila in csv.DictReader(io.StringIO(texto)):
            if fila["time"] != "time":  # cada parte de la respuesta repite la cabecera
                out[(f"carga-{a}", fila["variable"], int(fila["time"]))] = float(fila["valor"])
    return out


def comparar(s: Sistema) -> dict:
    g = s.generador()
    quiero, tengo = esperado(g[0]), guardado(s.base, g[0]["series"])
    return {
        "generador": g[1], "esperados": len(quiero), "guardados": len(tengo),
        "faltan": len(quiero.keys() - tengo.keys()), "sobran": len(tengo.keys() - quiero.keys()),
        "valor_distinto": sum(1 for k, v in quiero.items() if k in tengo and tengo[k] != v),
    }


def sin_perdidas(r: dict) -> bool:
    return r["faltan"] == r["sobran"] == r["valor_distinto"] == r["generador"]["rechazadas"] == 0


def esperar_cola(s: Sistema, tope: int, plazo: float) -> bool:
    limite = time.monotonic() + plazo
    while time.monotonic() < limite:
        try:
            if s.cola() <= tope:
                return True
        except Exception as exc:  # un error pasajero al preguntar no tiene que tirar la corrida
            print(f"  no se pudo leer la cola: {exc}")
        time.sleep(1)
    return False


def terminar_generador(s: Sistema, plazo: float) -> None:
    limite = time.monotonic() + plazo
    while len(s.generador()) < 2:
        if time.monotonic() > limite:
            raise RuntimeError("el generador no terminó a tiempo")
        time.sleep(2)


def recursos(o: Observador) -> dict:
    """CPU mediana y memoria máxima de cada contenedor."""
    out: dict[str, dict] = {}
    for nombre in sorted({r[1] for r in o.recursos}):
        filas = [r for r in o.recursos if r[1] == nombre]
        mem = [m.split("/")[0].strip() for m in (f[3] for f in filas)]
        out[nombre.removeprefix(PROYECTO + "-")] = {
            "cpu_mediana": statistics.median(float(f[2].rstrip("%")) for f in filas), "memoria_max": max(mem, key=en_mib)}
    return out


def en_mib(texto: str) -> float:
    n, u = re.match(r"([\d.]+)(\w+)", texto).groups()
    return float(n) * {"B": 1 / 2**20, "KiB": 1 / 1024, "MiB": 1, "GiB": 1024}[u]


def salud(s: Sistema) -> dict:
    ids = s.compose("ps", "-aq").split()
    r = subprocess.run(["docker", "inspect", "--format", "{{.Name}} {{.State.OOMKilled}} {{.RestartCount}}", *ids], capture_output=True, text=True)
    return {"sin_memoria": [x.split()[0] for x in r.stdout.splitlines() if x.split()[1] == "true"]}


def vectores() -> dict:
    """Condición 4: búsqueda con pgvector en la misma base, mientras entra la carga."""
    with psycopg.connect(ADMIN, autocommit=True) as c:
        c.execute("create table manuales_prueba (id int, e vector(768))")
        c.execute("insert into manuales_prueba select g, (select array_agg(sin(g * i)) from generate_series(1, 768) i)::vector from generate_series(1, 200) g")
        t = time.perf_counter()
        filas = c.execute("select id from manuales_prueba order by e <=> (select e from manuales_prueba where id = 7) limit 4").fetchall()
        ms = (time.perf_counter() - t) * 1000
        ext = c.execute("select extname, extversion from pg_extension where extname in ('timescaledb', 'vector') order by 1").fetchall()
        licencia = c.execute("show timescaledb.license").fetchone()[0]
        c.execute("drop table manuales_prueba")
    return {"extensiones": dict(ext), "licencia_activa": licencia, "mas_cercano_correcto": filas[0][0] == 7, "ms": round(ms, 1)}


def condicion_1(s: Sistema, corta: bool) -> dict:
    segundos = 30 if corta else 900
    s.env |= {"SERIES": "600", "SEGUNDOS": str(segundos)}
    escribir_mapeo(600)
    s.levantar("nats", "nucleo", "persistencia", s.servicio)
    s.compose("up", "-d", "--no-build", "generador")
    o = Observador(s)
    o.start()
    time.sleep(segundos / 2)
    v = vectores() if s.base == "timescale" else None
    terminar_generador(s, segundos)
    t = time.monotonic()
    vacia = esperar_cola(s, 0, 60)
    vaciado = time.monotonic() - t
    o.cerrar()
    r = comparar(s)
    ventana = min(300, segundos / 3)
    primeros = statistics.median(m for t, m in o.cola if t <= ventana)
    ultimos = statistics.median(m for t, m in o.cola if segundos - ventana <= t <= segundos)
    # Un atraso del generador con reintentos o con cola es una falla del sistema, no una corrida inválida.
    a_tiempo = r["generador"]["atraso_max_ms"] < ATRASO_MAXIMO_MS
    valida = a_tiempo or r["generador"]["reintentos"] > 0 or ultimos - primeros > TOLERANCIA_COLA
    c4 = v and v["mas_cercano_correcto"] and set(v["extensiones"]) == {"timescaledb", "vector"} and v["licencia_activa"] == "apache"
    return r | {
        "cola_mediana_primeros": primeros, "cola_mediana_ultimos": ultimos, "cola_maxima": max(m for _, m in o.cola),
        "cola_vacia_al_final": vacia, "segundos_hasta_vaciar": round(vaciado, 1), "recursos": recursos(o), "vectores": v,
        "cumple_4": c4, "valida": valida, "cumple": a_tiempo and sin_perdidas(r) and ultimos - primeros <= TOLERANCIA_COLA,
    }


def condicion_2(s: Sistema, corta: bool) -> dict:
    antes, corte, despues = (5, 15, 15) if corta else (120, 600, 240)
    s.env |= {"SERIES": "60", "SEGUNDOS": str(antes + corte + despues)}
    escribir_mapeo(60)
    s.levantar("nats", "nucleo", "persistencia", s.servicio)
    s.compose("up", "-d", "--no-build", "generador")
    o = Observador(s)
    o.start()
    time.sleep(antes)
    s.compose("stop", s.servicio)
    detenida = time.monotonic()
    time.sleep(corte)
    vuelta = time.monotonic()
    s.compose("start", s.servicio)
    al_dia = esperar_cola(s, AL_DIA, LIMITE_RECUPERACION)
    recuperacion = time.monotonic() - vuelta
    terminar_generador(s, despues + 120)
    esperar_cola(s, 0, 60)
    o.cerrar()
    r = comparar(s)
    return r | {
        "corte_s": round(vuelta - detenida, 1), "cola_maxima": max(m for _, m in o.cola),
        "recuperacion_s": round(recuperacion, 1), "recursos": recursos(o),
        "valida": True, "cumple": sin_perdidas(r) and al_dia and recuperacion < LIMITE_RECUPERACION,
    }


def cargar_30_dias(s: Sistema, dias: int) -> int:
    """Tres variables a 1 Hz, en orden de tiempo, un día por vez."""
    if s.base == "timescale":
        with psycopg.connect(ADMIN, autocommit=True) as c:
            for d in range(dias):
                c.execute("""
insert into telemetria.mediciones (hora, ts_ns, fuente, activo, variable, unidad, valor)
select timestamptz 'epoch' + (ts / 1000) * interval '1 microsecond', ts, 'carga-01', 'equipo-1', v.variable, v.unidad,
       v.base + 2 * sin(ts / 1e9 / 300)
from (select %s + g::bigint * 1000000000 + 123456789 as ts from generate_series(0, 86399) g) t
cross join (values ('temperatura', '°C', 80.0), ('velocidad', 'rad/s', 150.0), ('presion', 'kPa', 700.0)) v(variable, unidad, base)
""", (int((INICIO_30_DIAS + d * UN_DIA).timestamp()) * 10**9,))
            # En 30 días de uso esto ya lo habría hecho autovacuum; así no corre en medio de las consultas.
            c.execute("vacuum (analyze) telemetria.mediciones")
            c.execute("checkpoint")
            return c.execute("select count(*) from telemetria.mediciones").fetchone()[0]
    import math
    for d in range(dias):
        base = int((INICIO_30_DIAS + d * UN_DIA).timestamp())
        for h in range(0, 86400, 3600):
            lineas = []
            for g in range(h, h + 3600):
                onda = 2 * math.sin((base + g) / 300)
                for (var, uni), b in zip(VARIABLES, (80.0, 150.0, 700.0)):
                    lineas.append(f"telemetria,activo=equipo-1,fuente=carga-01,unidad={uni},variable={var} valor={b + onda!r} {(base + g) * 10**9 + 123456789}")
            pedido = urllib.request.Request(f"{INFLUX}/write?db=middleware&precision=ns", data="\n".join(lineas).encode(), method="POST")
            assert urllib.request.urlopen(pedido, timeout=120).status == 204
    return int(influx("select count(valor) from telemetria", csv_=True).splitlines()[1].split(",")[-1])


def condicion_3(s: Sistema, corta: bool) -> dict:
    dias, consultas = (3, 20) if corta else (30, 100)
    s.levantar(s.servicio)
    subprocess.run(["docker", "update", "--cpus", "4", s.contenedor], check=True, capture_output=True)
    t = time.monotonic()
    filas = cargar_30_dias(s, dias)
    carga = time.monotonic() - t
    subprocess.run(["docker", "update", "--cpus", "0.5", s.contenedor], check=True, capture_output=True)
    en_carga = salud(s)["sin_memoria"]
    s.compose("restart", "-t", "120", s.servicio)
    s.compose("up", "-d", "--no-build", "--wait", s.servicio)
    azar, tiempos = random.Random(20261228), []
    for _ in range(consultas):
        desde = INICIO_30_DIAS + azar.randrange(dias) * UN_DIA
        variable = azar.choice(VARIABLES)[0]
        ns = int(desde.timestamp()) * 10**9
        t = time.perf_counter()
        if s.base == "timescale":
            with psycopg.connect(ADMIN) as c:
                n = c.execute(RESUMEN_SQL, ("equipo-1", variable, desde, desde + UN_DIA, ns, ns + 86400 * 10**9)).fetchone()[0]
        else:
            q = (f"select count(valor), min(valor), max(valor), mean(valor) from telemetria where activo = 'equipo-1' and "
                 f"variable = '{variable}' and time >= {ns} and time < {ns + 86400 * 10**9} group by unidad, fuente")
            n = sum(int(f["count"]) for f in csv.DictReader(io.StringIO(influx(q, csv_=True))))
        tiempos.append(time.perf_counter() - t)
        assert n == 86400, f"el resumen contó {n}"
    orden = sorted(tiempos)
    p95 = orden[int(0.95 * len(orden) + 0.999) - 1]
    disco = subprocess.run(["docker", "exec", s.contenedor, "du", "-sm", "/var/lib/postgresql/data" if s.base == "timescale" else "/var/lib/influxdb"],
                           capture_output=True, text=True).stdout.split("\t")[0]
    tabla = None
    if s.base == "timescale":  # du incluye el WAL; esto es solo la tabla con su índice
        with psycopg.connect(ADMIN) as c:
            tabla = c.execute("select hypertable_size('telemetria.mediciones') / 1048576").fetchone()[0]
    (s.salida / "tiempos.csv").write_text("segundos\n" + "\n".join(f"{x:.4f}" for x in tiempos) + "\n", encoding="utf-8")
    return {"filas": filas, "carga_s": round(carga), "disco_mib": int(disco), "tabla_mib": tabla and int(tabla), "sin_memoria_en_la_carga": en_carga, "consultas": consultas,
            "p50_s": round(statistics.median(tiempos), 3), "p95_s": round(p95, 3), "max_s": round(orden[-1], 3), "primera_s": round(tiempos[0], 3),
            "valida": filas == dias * 86400 * 3, "cumple": filas == dias * 86400 * 3 and p95 < LIMITE_P95}


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--base", choices=["timescale", "influx"], required=True)
    ap.add_argument("--condicion", type=int, choices=[1, 2, 3], required=True)
    ap.add_argument("--corrida", type=int, required=True)
    ap.add_argument("--corta", action="store_true")
    a = ap.parse_args()
    salida = AQUI / "resultados" / f"{a.base}-c{a.condicion}-r{a.corrida}{'-corta' if a.corta else ''}"
    salida.mkdir(parents=True, exist_ok=a.corta)  # una corrida de verdad no se pisa
    s = Sistema(a.base, salida)
    s.compose("build", "nucleo", "persistencia", "generador")
    inicio = datetime.now().isoformat(timespec="seconds")
    try:
        r = {1: condicion_1, 2: condicion_2, 3: condicion_3}[a.condicion](s, a.corta)
        r |= salud(s)
        if a.base == "timescale":
            with psycopg.connect(ADMIN) as c:
                r["configuracion"] = {n: c.execute(f"show {n}").fetchone()[0] for n in
                                      ("shared_buffers", "work_mem", "max_wal_size", "synchronous_commit", "server_version")}
        r = {"base": a.base, "condicion": a.condicion, "corrida": a.corrida, "inicio": inicio, "fin": datetime.now().isoformat(timespec="seconds")} | r
        (salida / "resumen.json").write_text(json.dumps(r, ensure_ascii=False, indent=2), encoding="utf-8")
        print(json.dumps({k: v for k, v in r.items() if k not in ("recursos", "configuracion")}, ensure_ascii=False))
        for x in r.get("recursos", {}).items():
            print("  ", *x)
    finally:
        for servicio in ("persistencia", "nucleo", s.servicio):
            try:
                (salida / f"{servicio}.log").write_text(s.compose("logs", "--no-log-prefix", "--tail", "400", servicio), encoding="utf-8")
            except RuntimeError:
                pass
        s.compose("down", "-v", "--remove-orphans")


if __name__ == "__main__":
    main()
