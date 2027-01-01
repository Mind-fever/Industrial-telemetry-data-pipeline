"""Una corrida de docs/v2/003-capacidad-y-latencia: levanta el sistema con volúmenes nuevos, mide, compara la base
con lo esperado, guarda todo en resultados/<nombre>/ y baja lo suyo. Las series completas las hace serie.py.

    python ensayo.py construir
    python ensayo.py capacidad --nombre suelta-600 --carga 600 --segundos 300
    python ensayo.py latencia --nombre suelta-20ms --carga adaptadores --espera 20

Solo toca el proyecto de Compose v2-capacidad.
"""

from __future__ import annotations

import argparse
import csv
import io
import json
import os
import re
import shutil
import subprocess
import tempfile
import threading
import time
import urllib.parse
import urllib.request
from datetime import datetime
from pathlib import Path

import reglas

AQUI = Path(__file__).resolve().parent
REPO = AQUI.parents[1]
RESULTADOS = AQUI / "resultados"
PROYECTO = "v2-capacidad"
AUXILIAR = f"{PROYECTO}-lector"  # lee los cgroups; no es de Compose
PERFILADOR = f"{PROYECTO}-perfil"  # pide el perfil del núcleo desde su misma red; tampoco es de Compose
PPROF = "127.0.0.1:6060"
# La misma imagen base del Dockerfile de los componentes propios.
ALPINE = "alpine:3.24.4@sha256:f59abe656b692d901e184be3445e084786602108599d2a51d229c0f5a48c71bf"
JSZ = "http://127.0.0.1:38222/jsz?streams=1"
LATENCIAS = "http://127.0.0.1:38091/latencias"
INFLUX = "http://127.0.0.1:38086"
TIMESCALE = "postgresql://postgres:postgres@127.0.0.1:35432/telemetria"
VARIABLES = [("temperatura", "°C"), ("velocidad", "rad/s"), ("presion", "kPa")]
ADAPTADORES = ["mosquitto", "simulador-modbus", "simulador-mqtt", "adaptador-modbus", "adaptador-mqtt"]
CARGA_ADAPTADORES = 60


# --- Lo propio de cada base ----------------------------------------------------------------------------------

class Influx:
    servicio, compose, entorno = "influxdb", [], {}

    def _csv(self, consulta: str) -> list[dict]:
        url = f"{INFLUX}/query?" + urllib.parse.urlencode({"db": "middleware", "q": consulta, "epoch": "ns", "chunked": "true"})
        with urllib.request.urlopen(urllib.request.Request(url, headers={"Accept": "application/csv"}), timeout=120) as r:
            texto = r.read().decode()
        # Cada parte de la respuesta repite la cabecera.
        return [f for f in csv.DictReader(io.StringIO(texto)) if f["time"] != "time"]

    def cantidad(self) -> int:
        filas = self._csv("select count(valor) from telemetria")
        return int(filas[0]["count"]) if filas else 0

    def leer(self, activo: str) -> dict[tuple[str, int], float]:
        filas = self._csv(f"select valor, variable from telemetria where fuente = 'carga-01' and activo = '{activo}'")
        return {(f["variable"], int(f["time"])): float(f["valor"]) for f in filas}


class Timescale:
    """Traída de la etapa 2; en esta etapa no se probó. Necesita docker-compose.v2.yml, que está en v2-recorrido-minimo."""
    servicio, compose, entorno = "timescaledb", ["docker-compose.v2.yml"], {"TIMESCALE_PUERTO": "35432"}

    def _filas(self, sql: str, *args) -> list[tuple]:
        import psycopg
        with psycopg.connect(TIMESCALE) as c:
            return c.execute(sql, args).fetchall()

    def cantidad(self) -> int:
        return self._filas("select count(*) from telemetria.mediciones")[0][0]

    def leer(self, activo: str) -> dict[tuple[str, int], float]:
        filas = self._filas("select variable, ts_ns, valor from telemetria.mediciones where fuente = 'carga-01' and activo = %s", activo)
        return {(v, ts): x for v, ts, x in filas}


BASES = {"influx": Influx, "timescale": Timescale}


# --- El sistema ----------------------------------------------------------------------------------------------

def docker(*args: str, plazo: float = 120) -> str:
    r = subprocess.run(["docker", *args], capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=plazo)
    if r.returncode:
        raise RuntimeError(f"docker {' '.join(args[:3])}: {r.stderr[-800:]}")
    return r.stdout


def git(*args: str) -> str:
    return subprocess.run(["git", "-C", str(REPO), *args], capture_output=True, text=True, encoding="utf-8", check=True).stdout.strip()


def ajenos() -> list[str]:
    """Contenedores en marcha que no son de este ensayo."""
    filas = docker("ps", "--format", "{{.Names}}").splitlines()
    return [n for n in filas if not n.startswith(PROYECTO + "-")]


def leer_json(url: str) -> dict:
    with urllib.request.urlopen(url, timeout=5) as r:
        return json.load(r)


class Sistema:
    def __init__(self, base: str, cambios: dict[str, str] | None = None, copias: int = 1):
        self.base = BASES[base]()
        archivos = ["docker-compose.yml", *self.base.compose, "docker-compose.ensayo.yml"]
        if cambios or copias > 1:
            archivos.append("docker-compose.reparto.yml")
        faltan = [a for a in archivos if not (REPO / a).exists()]
        if faltan:
            raise SystemExit(f"falta {', '.join(faltan)}: con --base {base} hay que correrlo en la rama que lo tiene")
        self.cmd = ["docker", "compose", "-p", PROYECTO, *sum((["-f", a] for a in archivos), []), "--profile", "ensayo"]
        self.env = {**os.environ, "COMPOSE_PARALLEL_LIMIT": "1", **self.base.entorno, **(cambios or {}), "NUCLEO_COPIAS": str(copias)}
        if copias > 1:
            self.env["METRICAS_INSTANCIA"] = "si"

    def compose(self, *args: str, plazo: float = 300) -> str:
        r = subprocess.run([*self.cmd, *args], cwd=REPO, env=self.env, capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=plazo)
        if r.returncode:
            raise RuntimeError(f"compose {' '.join(args)}: {r.stderr[-1500:]}")
        return r.stdout

    def bajar(self) -> None:
        subprocess.run(["docker", "rm", "-f", AUXILIAR, PERFILADOR, f"{PROYECTO}-perf", f"{PROYECTO}-testigo"], capture_output=True, timeout=60)
        self.compose("down", "-v", "--remove-orphans")

    def contenedores(self) -> list[dict]:
        ids = self.compose("ps", "-aq").split()
        return json.loads(docker("inspect", *ids)) if ids else []

    def cola(self) -> int:
        for s in leer_json(JSZ)["account_details"][0]["stream_detail"]:
            if s["name"] == "TELEMETRIA":
                return s["state"]["messages"]
        raise RuntimeError("no está el stream TELEMETRIA")

    def esperar_cola(self, tope: int, plazo: float, cada: float = 0.5) -> bool:
        limite = time.monotonic() + plazo
        while time.monotonic() < limite:
            try:
                if self.cola() <= tope:
                    return True
            except Exception:  # un error pasajero no corta la espera; si dura, vence el plazo
                pass
            time.sleep(cada)
        return False


def servicio_de(c: dict) -> str:
    return c["Config"]["Labels"]["com.docker.compose.service"]


def construir(base: str = "influx", solo: list[str] | None = None) -> None:
    """De a una imagen: en paralelo, esta PC se quedó sin memoria (A11)."""
    s = Sistema(base)
    for servicio in solo or ("nucleo", "persistencia", "generador", "adaptador-modbus", "adaptador-mqtt", "simulador-modbus", "simulador-mqtt"):
        s.compose("build", servicio, plazo=900)


# --- Lo que se observa durante la corrida --------------------------------------------------------------------

class Observador:
    """Cola cada 2 s; cgroups, y CPU y frecuencia de la notebook, cada 5 s. Las horas son las de la PC (time.time)."""

    def __init__(self, s: Sistema, solo_notebook: bool = False):
        self.s, self.fin = s, threading.Event()
        self.cola: list[tuple[float, int]] = []
        self.cola_perdidas = 0
        self.cgroup: list[dict] = []      # una fila por contenedor y muestra
        self.notebook: list[tuple[float, float, float]] = []
        # El nombre de cada copia incluye su número; con una sola, se usa el del servicio.
        cs = [c for c in s.contenedores() if servicio_de(c) in (*reglas.LIMITES, s.base.servicio)]
        veces = [servicio_de(c) for c in cs]
        self.nombres = {c["Id"]: servicio_de(c) if veces.count(servicio_de(c)) == 1 else
                        f"{servicio_de(c)}-{c['Config']['Labels']['com.docker.compose.container-number']}" for c in cs}
        self.procesos = [self._lector_notebook()] + ([] if solo_notebook else [self._lector_cgroup()])
        funciones = [lambda: self._leer_notebook(self.procesos[0])] + ([] if solo_notebook else [self._cola, lambda: self._leer_cgroup(self.procesos[1])])
        self.hilos = [threading.Thread(target=f, daemon=True) for f in funciones]
        for h in self.hilos:
            h.start()

    def _lector_cgroup(self) -> subprocess.Popen:
        # Desde afuera y en solo lectura, como scripts/cgroup-recursos.ps1: leer con docker exec cargaría lo que se mide.
        programa = f"""
while true; do
  echo "T $(cut -d' ' -f1 /proc/uptime)"
  for i in {' '.join(self.nombres)}; do
    m=/cg/memory/docker/$i
    [ -d $m ] || continue
    echo "C $i"
    echo "cpu_ns $(cat /cg/cpuacct/docker/$i/cpuacct.usage)"
    cat /cg/cpu/docker/$i/cpu.stat
    echo "failcnt $(cat $m/memory.failcnt)"
    grep '^oom_kill ' $m/memory.oom_control
    grep -E '^total_(rss|cache) ' $m/memory.stat
  done
  echo "FIN"
  sleep 5
done"""
        return subprocess.Popen(["docker", "run", "--rm", "--name", AUXILIAR, "--network", "none", "-v", "/sys/fs/cgroup:/cg:ro",
                                 ALPINE, "sh", "-c", programa], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)

    def _leer_cgroup(self, p: subprocess.Popen) -> None:
        hora = uptime = 0.0
        fila: dict = {}
        grupo: list[dict] = []
        for linea in p.stdout:
            clave, _, valor = linea.strip().partition(" ")
            if clave == "T":
                hora, uptime, grupo = time.time(), float(valor), []
            elif clave == "C":
                fila = {"hora": hora, "uptime": uptime, "contenedor": self.nombres[valor]}
                grupo.append(fila)
            elif clave == "FIN":
                self.cgroup += grupo  # solo muestras completas
            elif valor and fila:
                fila[clave] = int(valor)

    def _lector_notebook(self) -> subprocess.Popen:
        # Por CIM y no con Get-Counter, porque los nombres de los contadores cambian con el idioma de Windows.
        programa = ("while ($true) { $x = Get-CimInstance Win32_PerfFormattedData_Counters_ProcessorInformation -Filter \"Name='_Total'\"; "
                    "[Console]::WriteLine(\"$($x.PercentProcessorTime) $($x.PercentProcessorPerformance)\"); Start-Sleep 5 }")
        return subprocess.Popen(["powershell.exe", "-NoProfile", "-Command", programa],
                                stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)

    def _leer_notebook(self, p: subprocess.Popen) -> None:
        for linea in p.stdout:
            partes = linea.split()
            if len(partes) == 2:
                self.notebook.append((time.time(), float(partes[0]), float(partes[1])))

    def _cola(self) -> None:
        while not self.fin.wait(2):
            try:
                self.cola.append((time.time(), self.s.cola()))
            except Exception:  # se cuenta; si faltan las de un minuto entero, la corrida no vale
                self.cola_perdidas += 1

    def cerrar(self) -> None:
        self.fin.set()
        subprocess.run(["docker", "rm", "-f", AUXILIAR], capture_output=True, timeout=60)
        self.procesos[0].kill()
        for h in self.hilos:
            h.join(timeout=15)

    def guardar(self, carpeta: Path, t0: float) -> None:
        def escribir(nombre: str, cabecera: list[str], filas) -> None:
            with (carpeta / nombre).open("w", newline="", encoding="utf-8") as f:
                csv.writer(f).writerows([cabecera, *filas])
        escribir("cola.csv", ["segundo", "mensajes"], ((round(t - t0, 1), m) for t, m in self.cola))
        escribir("notebook.csv", ["segundo", "cpu_total_pct", "frecuencia_pct_de_la_nominal"], ((round(t - t0, 1), c, f) for t, c, f in self.notebook))
        campos = ["uptime", "contenedor", "cpu_ns", "nr_periods", "nr_throttled", "throttled_time", "total_rss", "total_cache", "failcnt", "oom_kill"]
        escribir("cgroup.csv", ["segundo", *campos], ([round(x["hora"] - t0, 1), *(x.get(c) for c in campos)] for x in self.cgroup))


def suma_de_subidas(valores: list[int]) -> int:
    """Incremento de un contador que puede volver a cero si el contenedor se detuvo y arrancó (corte de la base)."""
    return sum(b - a if b >= a else b for a, b in zip(valores, valores[1:]))


def resumir_contenedores(muestras: list[dict], inspeccion: list[dict], nombres: dict[str, str], desde: float, hasta: float) -> dict:
    """CPU y frenado entre desde y hasta; memoria máxima de toda la corrida."""
    out = {}
    for c in inspeccion:
        if c["Id"] not in nombres:
            continue
        nombre = nombres[c["Id"]]
        todas = [m for m in muestras if m["contenedor"] == nombre]
        ventana = [m for m in todas if desde <= m["hora"] <= hasta]
        x = {"limite_cpu": c["HostConfig"]["NanoCpus"] / 1e9, "limite_mib": c["HostConfig"]["Memory"] / 2**20,
             "sin_memoria": c["State"]["OOMKilled"] or any(m.get("oom_kill") for m in todas),
             "reinicios": c["RestartCount"], "detenido": not c["State"]["Running"], "codigo": c["State"]["ExitCode"],
             "imagen": c["Image"]}
        if todas:
            x |= {"rss_max_mib": round(max(m["total_rss"] for m in todas) / 2**20, 1), "failcnt": max(m["failcnt"] for m in todas)}
        if len(ventana) > 1:
            dif = {k: suma_de_subidas([m[k] for m in ventana]) for k in ("cpu_ns", "nr_periods", "nr_throttled", "throttled_time")}
            segundos = ventana[-1]["uptime"] - ventana[0]["uptime"]
            x |= {"cpu_nucleos": round(dif["cpu_ns"] / 1e9 / segundos, 4), "frenado": round(dif["nr_throttled"] / max(1, dif["nr_periods"]), 4),
                  "frenado_s": round(dif["throttled_time"] / 1e9, 2), "ventana_s": round(segundos, 1)}
        out[nombre] = x
    return out


def uso_de_cpu(muestras: list[dict], nombre: str, ventanas: list[tuple[float, float]]) -> float | None:
    """Núcleos de CPU de un contenedor en varias ventanas juntas; None si en alguna no hay dos muestras."""
    ns = segundos = 0.0
    for desde, hasta in ventanas:
        v = [m for m in muestras if m["contenedor"] == nombre and desde <= m["hora"] <= hasta]
        if len(v) < 2:
            return None
        ns += suma_de_subidas([m["cpu_ns"] for m in v])
        segundos += v[-1]["uptime"] - v[0]["uptime"]
    return round(ns / 1e9 / segundos, 4)


def resumir_notebook(muestras: list[tuple[float, float, float]], t0: float, fin: float, minuto: float) -> dict:
    cpu = [(t - t0, c) for t, c, _ in muestras]
    frec = [(t - t0, f) for t, _, f in muestras]
    # El envío termina apenas antes del minuto justo (299,99 s): sin el margen se perdería el último, el que más importa.
    minutos = int((fin + 0.05 * minuto) // minuto)
    return {"cpu_por_minuto": [reglas.mediana(cpu, i * minuto, (i + 1) * minuto) for i in range(minutos)],
            "frecuencia_segundo_minuto": reglas.mediana(frec, minuto, 2 * minuto),
            "frecuencia_ultimo_minuto": reglas.mediana(frec, fin - minuto, fin)}


# --- Comparación con lo esperado -----------------------------------------------------------------------------

def escribir_mapeo(carpeta: Path, series: int) -> None:
    lineas = ["fuente: carga-01", "entradas:"]
    for i in range(series):
        variable, unidad = VARIABLES[i % 3]
        lineas.append(f'  - {{origen: "s-{i}", activo: carga-{i // 3 + 1}, variable: {variable}, unidad: "{unidad}", factor: 1, desplazamiento: 0}}')
    (carpeta / "carga-01.yaml").write_text("\n".join(lineas) + "\n", encoding="utf-8")


def esperado(inicio_ns: int, series: int, enviados: int, activo: int) -> dict[tuple[str, int], float]:
    """Lo que el generador envió de un activo: la misma cuenta que hace main.go."""
    out = {}
    for i in range(3 * (activo - 1), min(3 * activo, series)):
        for k in range((enviados - i + series - 1) // series):
            out[VARIABLES[i % 3][0], inicio_ns + k * 10**9 + i * 10**9 // series] = i + (k % 1000) / 1024
    return out


def comparar(leer, cantidad: int, inicio_ns: int, series: int, enviados: int) -> dict:
    """Evento por evento, de a un activo para no tener millones en memoria."""
    r = {"esperados": enviados, "guardados": cantidad, "faltan": 0, "sobran": 0, "valor_distinto": 0}
    vistos = 0
    for activo in range(1, (series + 2) // 3 + 1):
        quiero, tengo = esperado(inicio_ns, series, enviados, activo), leer(f"carga-{activo}")
        vistos += len(tengo)
        r["faltan"] += len(quiero.keys() - tengo.keys())
        r["sobran"] += len(tengo.keys() - quiero.keys())
        r["valor_distinto"] += sum(1 for k, v in quiero.items() if k in tengo and tengo[k] != v)
    r["sobran"] += cantidad - vistos  # puntos de otra fuente o de otro activo
    return r


def ultimos_contadores(log: str, primero: str) -> dict[str, int]:
    """Los de la última línea del log que los trae; primero es el campo con el que se la reconoce."""
    lineas = [x for x in log.splitlines() if re.search(rf"\b{primero}=\d", x)]
    return {k: int(v) for k, v in re.findall(r"(\w+)=(\d+)", lineas[-1])} if lineas else {}


def comparar_contadores(modbus: dict, mqtt: dict, nucleo: dict, persistencia: dict, puntos: int) -> list[str]:
    """Con los adaptadores no hay un conjunto esperado: todo lo leído tiene que aparecer igual en cada paso."""
    leidas = modbus.get("leidas", 0) + mqtt.get("leidas", 0)
    pasos = {"enviadas": modbus.get("enviadas", 0) + mqtt.get("enviadas", 0), "publicadas": nucleo.get("publicadas"),
             "escritas": persistencia.get("escritos"), "puntos en la base": puntos}
    m = [f"leídas {leidas}, {n} {v}" for n, v in pasos.items() if v != leidas]
    m += [f"{n}: {c[k]} {k}" for n, c in (("modbus", modbus), ("mqtt", mqtt)) for k in ("descartadas", "rechazadas") if c.get(k)]
    return m if leidas else ["no hubo lecturas"]


def escrituras(log: str, desde: float, hasta: float) -> dict:
    """Escrituras por segundo y eventos por lote, entre la primera y la última muestra de la ventana."""
    filas = []
    for linea in log.splitlines():
        if "telemetria: ts=" in linea:
            c = {k: int(v) for k, v in re.findall(r"(\w+)=(\d+)", linea)}
            if desde <= c["ts"] / 1e9 <= hasta:
                filas.append((c["ts"] / 1e9, c["escritos"], c["escrituras_204"]))
    if len(filas) < 2 or filas[-1][2] == filas[0][2]:
        return {}
    (t1, e1, n1), (t2, e2, n2) = filas[0], filas[-1]
    return {"escrituras_por_s": round((n2 - n1) / (t2 - t1), 2), "eventos_por_lote": round((e2 - e1) / (n2 - n1), 1)}


# --- Una corrida ---------------------------------------------------------------------------------------------

def correr(nombre: str, tipo: str, carga: int | str, segundos: int, espera: int = 100, cambios: dict[str, str] | None = None, copias: int = 1,
           reparto: str = "dns", base: str = "influx", raiz: Path = RESULTADOS, minuto: int = 60, descarte: int = 20,
           corte: tuple[int, int, int] | None = None, paralelo: int = 64, perfil: int = 0, cpu_desde: int | None = None,
           imagen: str = "", perfil_por_seg: int = 0, al_lado=None, evento_de_mas: bool = False) -> dict:
    """tipo: capacidad, latencia o corte (antes, detenida, después; en segundos). minuto se achica solo en la prueba corta.

    De docs/v2/004: paralelo son los lugares del generador; perfil, los segundos de perfil de CPU del núcleo, que empieza al terminar el
    descarte; cpu_desde, el segundo desde el que se mide la CPU; imagen, la del núcleo, si no es la recién construida;
    perfil_por_seg, las muestras por segundo del perfil (0: las 100 de Go).

    De docs/v2/005: al_lado crea lo que acompaña a la corrida (perf.AlLado); evento_de_mas compara además contra uno que nunca se envió."""
    if ajenos():
        raise SystemExit(f"hay otros contenedores en marcha: {', '.join(ajenos())}. Detenelos antes de medir.")
    con_adaptadores = carga == "adaptadores"
    if corte:
        segundos = sum(corte)
    carpeta = raiz / nombre
    carpeta.mkdir(parents=True)  # una corrida no pisa a otra
    r = {"nombre": nombre, "tipo": tipo, "carga": CARGA_ADAPTADORES if con_adaptadores else carga, "con_adaptadores": con_adaptadores,
         "segundos": segundos, "espera_ms": espera, "cambios": cambios or {}, "copias": copias, "reparto": reparto, "base": base, "minuto": minuto,
         "paralelo": paralelo, "perfil_s": perfil, "perfil_por_seg": perfil_por_seg, "descarte": descarte, "imagen_del_nucleo": imagen,
         "commit": git("rev-parse", "HEAD"), "modificados": git("status", "--porcelain").splitlines(),
         "comienzo": datetime.now().isoformat(timespec="seconds"), "sin_observacion": []}
    s = Sistema(base, cambios, copias)
    s.env |= {"ESPERA_LOTE": f"{espera}ms", "SERIES": str(r["carga"]), "SEGUNDOS": str(segundos), "REPARTO": reparto, "EN_PARALELO": str(paralelo),
              "PPROF_ESCUCHA": PPROF if perfil else "", "PPROF_POR_SEGUNDO": str(perfil_por_seg or "")} | ({"NUCLEO_IMAGEN": imagen} if imagen else {})
    mapeos = Path(tempfile.mkdtemp(prefix="v2-capacidad-"))
    o = lado = None
    try:
        if not con_adaptadores:
            escribir_mapeo(mapeos, carga)
            s.env["MAPEOS_ENSAYO"] = mapeos.as_posix()
        s.bajar()
        s.compose("up", "-d", "--no-build", "--wait", "nats", s.base.servicio, "nucleo", "persistencia", *(ADAPTADORES if con_adaptadores else []))
        o = Observador(s)
        if con_adaptadores:
            t0 = time.time()
            lat0 = _latencias_en(t0 + descarte)
            disco0 = _disco(s, tipo)
            time.sleep(max(0, t0 + segundos - time.time()))
            fin, lat1 = t0 + segundos, leer_json(LATENCIAS)
            disco1 = _disco(s, tipo)
            inspeccion = s.contenedores()  # antes de detener nada
            _cerrar_adaptadores(s, r)
        else:
            s.compose("up", "-d", "--no-build", "--no-deps", "generador")
            t0 = _inicio_del_generador(s)
            if al_lado:
                lado = al_lado(carpeta, t0, segundos)
            lat0 = _latencias_en(t0 + descarte)
            disco0 = _disco(s, tipo)
            perfilado = _intentar(r, "perfil del núcleo", lambda: _perfilar(carpeta, perfil)) if perfil else None
            if corte:
                _cortar(s, r, t0, corte)
            _esperar_generador(s, r, carpeta, t0 + segundos)
            fin = t0 + r["generador"]["fin_envio_s"] if r["generador"] else time.time()
            r["cola_vacia_al_final"] = s.esperar_cola(0, 120)
            lat1 = _intentar(r, "latencias", lambda: leer_json(LATENCIAS))
            disco1 = _disco(s, tipo)
            inspeccion = s.contenedores()
        o.cerrar()
        o.guardar(carpeta, t0)
        if lado:
            r["al_lado"] = _intentar(r, "lo que acompaña a la corrida", lado.cerrar)
        r["contenedores"] = resumir_contenedores(o.cgroup, inspeccion, o.nombres, t0 + (min(descarte, segundos / 4) if cpu_desde is None else cpu_desde), fin)
        r["cpu_total"] = round(sum(c.get("cpu_nucleos", 0) for c in r["contenedores"].values()), 4)
        if not con_adaptadores and perfilado:
            r["perfil"] = resumir_perfil(o.cgroup, *perfilado, t0, fin, minuto)
            r["sin_observacion"] += [f"CPU del núcleo: {k}" for k in ("nucleo_durante", "nucleo_fuera") if r["perfil"][k] is None]
        if corte:
            r["cpu_por_fase"] = cpu_por_fase(o.cgroup, s.base.servicio, t0 + min(descarte, corte[0] / 2), t0 + r["corte_desde_s"], t0 + r["corte_hasta_s"], fin)
            r["sin_observacion"] += [f"CPU {fase} el corte" for fase, x in r["cpu_por_fase"].items() if x["total"] is None]
        if disco0:
            r["disco"] = {"segundos": round(disco1["hora"] - disco0["hora"], 1)} | {
                f"{x}_mib": round((disco1[x] - disco0[x]) / 2**20, 2) for x in disco0 if x != "hora"}
        r["notebook"] = resumir_notebook(o.notebook, t0, fin - t0, minuto)
        r["muestras_de_cola_perdidas"] = o.cola_perdidas
        if not con_adaptadores and not corte:
            relativa = [(t - t0, m) for t, m in o.cola]
            r["cola_segundo_minuto"] = reglas.mediana(relativa, minuto, 2 * minuto)
            r["cola_ultimo_minuto"] = reglas.mediana(relativa, fin - t0 - minuto, fin - t0)
            r["sin_observacion"] += [c for c in ("cola_segundo_minuto", "cola_ultimo_minuto") if r[c] is None]
        r["sin_observacion"] += [f"cgroup de {n}" for n, c in r["contenedores"].items() if "cpu_nucleos" not in c]
        if None in r["notebook"]["cpu_por_minuto"]:
            r["sin_observacion"].append("CPU de la notebook")
        if lat1:
            (carpeta / "latencias.json").write_text(json.dumps({"desde": lat0, "hasta": lat1}), encoding="utf-8")
            r["latencia"] = _intentar(r, "latencia", lambda: reglas.resumir_latencia(reglas.restar(lat0, lat1)))
        if not con_adaptadores and r["generador"]:
            g = r["generador"]
            comparacion = _intentar(r, "comparación con la base", lambda: comparar(s.base.leer, s.base.cantidad(), int(g["inicio_ns"]), carga, g["enviados"]))
            r |= comparacion or {}
            if evento_de_mas:
                # El control que tiene que dar que no: si se espera uno que nunca se envió, tiene que faltar ese y ninguno más.
                x = comparar(s.base.leer, s.base.cantidad(), int(g["inicio_ns"]), carga, g["enviados"] + 1)
                r["control_evento_de_mas"] = {k: x[k] for k in ("faltan", "sobran", "valor_distinto")}
        if copias > 1:
            s.compose("stop", "nucleo")  # al detenerse escribe sus contadores finales
            partes = [ultimos_contadores(_log(c), "recibidas").get("recibidas", 0) for c in s.contenedores() if servicio_de(c) == "nucleo"]
            r["recibidas_por_copia"] = partes
            r["reparto_copias"] = [round(p / max(1, sum(partes)), 4) for p in partes]
        log = s.compose("logs", "--no-log-prefix", "persistencia")
        r |= escrituras(log, t0 + descarte, fin)
        r["reentregas"] = ultimos_contadores("\n".join(x for x in log.splitlines() if "telemetria: ts=" in x), "escritos").get("reentregas")
        (carpeta / "persistencia.log").write_text(log, encoding="utf-8")
        for x in ("nucleo", "nats", s.base.servicio, *(ADAPTADORES if con_adaptadores else [])):
            (carpeta / f"{x}.log").write_text(s.compose("logs", "--no-log-prefix", "--tail", "400", x), encoding="utf-8")
        r["estado"], r["motivos"] = reglas.estado(r)
        r["terminado"] = datetime.now().isoformat(timespec="seconds")
        # Al final: un resumen.json incompleto no existe.
        (carpeta / "resumen.json").write_text(json.dumps(r, ensure_ascii=False, indent=1), encoding="utf-8")
        print(f"{nombre}: {r['estado']}" + "".join(f"\n    {m}" for m in r["motivos"]), flush=True)
        return r
    finally:
        if lado:
            lado.soltar()
        if o and not o.fin.is_set():
            o.cerrar()
        s.bajar()
        shutil.rmtree(mapeos, ignore_errors=True)  # la carpeta temporal que creó esta corrida


def _perfilar(carpeta: Path, segundos: int) -> tuple[float, float]:
    """Guarda nucleo.pb.gz y devuelve cuándo empezó y terminó. Desde otro contenedor con la red del núcleo: el puerto no se publica,
    y la CPU de quien lo pide no se le carga al núcleo."""
    desde = time.time()
    p = subprocess.run(["docker", "run", "--rm", "--name", PERFILADOR, "--network", f"container:{PROYECTO}-nucleo-1", ALPINE,
                        "wget", "-qO-", f"http://{PPROF}/debug/pprof/profile?seconds={segundos}"], capture_output=True, timeout=segundos + 60)
    if p.returncode or p.stdout[:2] != b"\x1f\x8b":
        raise RuntimeError(p.stderr.decode("utf-8", "replace")[-300:] or "la respuesta no es un perfil")
    (carpeta / "nucleo.pb.gz").write_bytes(p.stdout)
    return desde, time.time()


def resumir_perfil(cgroup: list[dict], desde: float, hasta: float, t0: float, fin: float, minuto: float) -> dict:
    """La CPU del núcleo según el cgroup, durante el perfil y fuera de él. El reparto lo hace perfil.py, leyendo nucleo.pb.gz."""
    return {"desde_s": round(desde - t0, 1), "hasta_s": round(hasta - t0, 1), "nucleo_durante": uso_de_cpu(cgroup, "nucleo", [(desde, hasta)]),
            # Un tercio de minuto de arranque, y lo que tarda en cerrar el perfil.
            "nucleo_fuera": uso_de_cpu(cgroup, "nucleo", [(t0 + minuto / 3, desde), (hasta + 1, fin)])}


def cpu_por_fase(cgroup: list[dict], base: str, inicio: float, desde: float, hasta: float, fin: float) -> dict:
    """Núcleos de los cuatro servicios antes, durante y después del corte. Durante, la base está detenida y no suma."""
    servicios = [n for n in ("nats", "nucleo", "persistencia", base)]
    fases = {"antes": (inicio, desde), "durante": (desde, hasta), "despues": (hasta, fin)}
    out = {}
    for fase, ventana in fases.items():
        x = {n: uso_de_cpu(cgroup, n, [ventana]) for n in servicios if not (fase == "durante" and n == base)}
        out[fase] = x | {"total": None if None in x.values() else round(sum(x.values()), 4)}
    return out


def comprobar_generador(nombre: str, carga: int, demora_ms: int, segundos: int = 120, paralelo: int = 256, raiz: Path = RESULTADOS, minuto: int = 60) -> dict:
    """El generador contra un receptor que solo contesta 204, sin el middleware (docs/v2/004)."""
    if ajenos():
        raise SystemExit(f"hay otros contenedores en marcha: {', '.join(ajenos())}. Detenelos antes de medir.")
    carpeta = raiz / nombre
    carpeta.mkdir(parents=True)
    r = {"nombre": nombre, "tipo": "generador", "carga": carga, "demora_ms": demora_ms, "segundos": segundos, "paralelo": paralelo, "minuto": minuto,
         "commit": git("rev-parse", "HEAD"), "comienzo": datetime.now().isoformat(timespec="seconds"), "sin_observacion": []}
    s = Sistema("influx")
    s.env |= {"SERIES": str(carga), "SEGUNDOS": str(segundos), "EN_PARALELO": str(paralelo), "DEMORA": f"{demora_ms}ms", "GENERADOR_DESTINO": "http://receptor:8080"}
    o = None
    try:
        s.bajar()
        s.compose("up", "-d", "--no-build", "--wait", "receptor")
        o = Observador(s, solo_notebook=True)
        s.compose("up", "-d", "--no-build", "--no-deps", "generador")
        t0 = _inicio_del_generador(s)
        _esperar_generador(s, r, carpeta, t0 + segundos)
        fin = t0 + r["generador"]["fin_envio_s"] if r["generador"] else time.time()
        o.cerrar()
        o.guardar(carpeta, t0)
        r["notebook"] = resumir_notebook(o.notebook, t0, fin - t0, minuto)
        r["terminado"] = datetime.now().isoformat(timespec="seconds")
        (carpeta / "resumen.json").write_text(json.dumps(r, ensure_ascii=False, indent=1), encoding="utf-8")
        return r
    finally:
        if o and not o.fin.is_set():
            o.cerrar()
        s.bajar()


def _log(c: dict) -> str:
    r = subprocess.run(["docker", "logs", c["Id"]], capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=120)
    return r.stdout + r.stderr


def _intentar(r: dict, que: str, f):
    try:
        return f()
    except Exception as e:
        r["sin_observacion"].append(f"{que}: {e}")
        return None


def _disco(s: Sistema, tipo: str) -> dict | None:
    """Bytes que NATS y la base mandaron al disco desde que arrancaron. El cgroup blkio de esta PC no trae contadores.

    Entra a los contenedores, así que se lee solo dos veces y solo en las corridas de latencia, que son las que lo informan."""
    if tipo != "latencia":
        return None
    d = {"hora": time.time()}
    for x in ("nats", s.base.servicio):
        d[x] = int(re.search(r"^write_bytes: (\d+)", docker("exec", f"{PROYECTO}-{x}-1", "cat", "/proc/1/io"), re.M)[1])
    return d


def _latencias_en(hora: float) -> dict:
    time.sleep(max(0, hora - time.time()))
    return leer_json(LATENCIAS)


def _lineas_del_generador(s: Sistema) -> list[dict]:
    return [json.loads(x) for x in s.compose("logs", "--no-log-prefix", "generador").splitlines() if x.startswith("{")]


def _inicio_del_generador(s: Sistema) -> float:
    for _ in range(30):
        lineas = _lineas_del_generador(s)
        if lineas:
            return int(lineas[0]["inicio_ns"]) / 1e9
        time.sleep(0.5)
    raise RuntimeError("el generador no arrancó: " + s.compose("logs", "generador")[-500:])


def _esperar_generador(s: Sistema, r: dict, carpeta: Path, fin: float) -> None:
    """Espera a que entregue todo. Si 3 min después sigue reintentando, se corta y la corrida falla."""
    try:
        docker("wait", f"{PROYECTO}-generador-1", plazo=max(1, fin - time.time()) + 180)
        r["generador_termino"] = True
    except subprocess.TimeoutExpired:
        r["generador_termino"] = False
        docker("stop", "-t", "10", f"{PROYECTO}-generador-1")  # al detenerlo escribe lo de cada segundo
    lineas = _lineas_del_generador(s)
    (carpeta / "generador.jsonl").write_text("\n".join(json.dumps(x, ensure_ascii=False) for x in lineas) + "\n", encoding="utf-8")
    r["generador"] = lineas[0] | lineas[-1] if "enviados" in lineas[-1] else None
    if r["generador_termino"] and not r["generador"]:
        r["sin_observacion"].append("resumen del generador")


def _cortar(s: Sistema, r: dict, t0: float, corte: tuple[int, int, int]) -> None:
    antes, detenida, _ = corte
    time.sleep(max(0, t0 + antes - time.time()))
    desde = time.time()
    s.compose("stop", s.base.servicio)
    t1 = time.time()
    time.sleep(detenida)
    r["cola_al_volver"] = s.cola()
    t2 = time.time()
    s.compose("start", s.base.servicio)
    # Al día: queda un segundo de carga o menos, como en la etapa 2.
    al_dia = s.esperar_cola(r["carga"], 600, cada=0.2)
    r |= {"corte_desde_s": round(desde - t0, 1), "corte_hasta_s": round(t2 - t0, 1)}
    r |= {"corte_s": round(t2 - t1, 1), "recuperacion_s": round(time.time() - t2, 1) if al_dia else None}


def _cerrar_adaptadores(s: Sistema, r: dict) -> None:
    """Corta la entrada, espera a que se vacíe todo y compara los contadores finales de cada paso."""
    s.compose("stop", "simulador-modbus", "simulador-mqtt")
    time.sleep(3)  # lo que ya entró a los adaptadores
    r["cola_vacia_al_final"] = s.esperar_cola(0, 120)
    time.sleep(1)
    puntos = s.base.cantidad()
    s.compose("kill", "-s", "SIGTERM", "adaptador-modbus", "adaptador-mqtt", "nucleo")
    time.sleep(3)
    s.compose("kill", "-s", "SIGTERM", "persistencia")
    time.sleep(3)
    logs = {servicio_de(c): _log(c) for c in s.contenedores()}
    pers = [x for x in logs["persistencia"].splitlines() if "telemetria: ts=" in x]
    r["contadores"] = {"modbus": ultimos_contadores(logs["adaptador-modbus"], "leidas"), "mqtt": ultimos_contadores(logs["adaptador-mqtt"], "leidas"),
                       "nucleo": ultimos_contadores(logs["nucleo"], "publicadas"), "persistencia": ultimos_contadores("\n".join(pers), "escritos"), "puntos": puntos}
    r["contadores_distintos"] = comparar_contadores(*r["contadores"].values())


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("tipo", choices=["construir", "capacidad", "latencia", "corte"])
    ap.add_argument("--nombre")
    ap.add_argument("--carga", default="600", help="eventos por segundo, o 'adaptadores'")
    ap.add_argument("--segundos", type=int)
    ap.add_argument("--espera", type=int, default=100, help="ESPERA_LOTE en ms")
    ap.add_argument("--duplicar", metavar="SERVICIO:RECURSO", help="por ejemplo nucleo:cpu")
    ap.add_argument("--copias", type=int, default=1)
    ap.add_argument("--reparto", choices=["dns", "turnos"], default="dns")
    ap.add_argument("--base", choices=list(BASES), default="influx")
    a = ap.parse_args()
    if a.tipo == "construir":
        return construir(a.base)
    if not a.nombre:
        ap.error("falta --nombre")
    correr(a.nombre, a.tipo, a.carga if a.carga == "adaptadores" else int(a.carga), a.segundos or {"capacidad": 300, "latencia": 140, "corte": 0}[a.tipo],
           a.espera, reglas.duplicar(*a.duplicar.split(":")) if a.duplicar else None, a.copias, a.reparto, a.base,
           corte=(120, 600, 240) if a.tipo == "corte" else None)


if __name__ == "__main__":
    main()
