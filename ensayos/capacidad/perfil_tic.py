"""En qué gasta CPU el núcleo, con un perfil que sirva (docs/v2/004, resultados.md, "Por qué falta casi la mitad").

    python perfil_tic.py             todas las partes, en orden. Si se corta, el mismo comando sigue
    python perfil_tic.py --resumen   solo las tablas y las conclusiones, desde lo guardado

1. Prueba corta con los controles. Si un dato no cumple lo que la conclusión necesita, se detiene.
2. El programa chico (cmd/prueba-perfil) sin cuota: por qué faltan muestras.
3. El mismo programa con 0,25 y 0,50 de CPU: si a 20 muestras por segundo se registra todo también con la cuota llena.
4. El núcleo a 20 por segundo, en las combinaciones de la 004. Solo con las cuotas en las que a 20 sirve, y con su propia prueba corta.

Los criterios se escribieron en resultados.md antes de medir.
"""

from __future__ import annotations

import argparse
import base64
import json
import math
import re
import statistics
import subprocess
from datetime import datetime
from pathlib import Path

import cola
import ensayo
import perfil
import reglas_004 as r4
from serie import Detener

RESULTADOS = ensayo.AQUI / "resultados-004" / "perfil-tic"
DEL_NUCLEO = ensayo.AQUI / "resultados-004" / "perfil-nucleo"
IMAGEN = f"{ensayo.PROYECTO}-prueba-perfil"
PERF = f"{ensayo.PROYECTO}-perf"
FORMAS = {"seguido": "sin parar", "ratos": "de a ratos", "fases": "por fases"}
CORRIDAS, SEGUNDOS = 3, 60
SIN_CUOTA = [("seguido", 100, None), ("ratos", 100, None), ("ratos", 20, None), ("seguido", 20, None)]
CUOTAS = (0.25, 0.5)
CON_CUOTA = [(f, h, c) for c in CUOTAS for f, h, _ in [*SIN_CUOTA, ("fases", 20, None)]]
LENTA = 20                                # muestras por segundo que se ponen a prueba

PARTES = {"trabajoA": 70, "trabajoB": 20, "trabajoC": 10}  # más o menos lo que hace cmd/prueba-perfil; la cuenta exacta viene con cada corrida
MINIMO, MAXIMO = 100 * r4.PERFIL_COMPLETO, 110  # % de la CPU del cgroup. De más también es un perfil que no sirve
TOLERANCIA = 5                            # puntos, en el reparto de las 3 corridas juntas
CORRELACION = 1.5                         # las muestras no son independientes: se agranda el error teórico

# El núcleo: el doble de largo que en la 004, para que el error del reparto alcance (resultados.md).
# Después del perfil y antes quedan 15 s o más: la CPU de afuera necesita dos lecturas del cgroup, que son cada 5 s.
NUCLEO = {"segundos": 290, "desde": 60, "perfil_s": 210, "perfil_por_seg": LENTA}
NUCLEO_CORTA = {"segundos": 140, "desde": 40, "perfil_s": 80}


# --- El programa chico ---------------------------------------------------------------------------------------

def nombre(forma: str, por_seg: int, cuota: float | None) -> str:
    return f"{forma}-{por_seg}" + (f"-c{cuota:.2f}".replace(".", "") if cuota else "")


def construir() -> None:
    subprocess.run(["docker", "build", "-t", IMAGEN, "--build-arg", "COMPONENTE=prueba-perfil", str(ensayo.REPO)], check=True)


def correr(forma: str, por_seg: int, cuota: float | None = None, segundos: int = SEGUNDOS) -> dict:
    """Una corrida en un contenedor nuevo. Sin cuota no tiene límite de CPU."""
    subprocess.run(["docker", "rm", "-f", IMAGEN], capture_output=True, timeout=60)
    limite = ["--cpus", str(cuota)] if cuota else []
    try:
        salida = ensayo.docker("run", "--rm", "--name", IMAGEN, *limite, "-e", f"FORMA={forma}", "-e", f"POR_SEG={por_seg}", "-e", f"SEGUNDOS={segundos}", IMAGEN, plazo=segundos + 90)
    finally:
        subprocess.run(["docker", "rm", "-f", IMAGEN], capture_output=True, timeout=60)
    return json.loads(salida) | {"cuota": cuota}


def periodo_ns(archivo: Path) -> int:
    """Cada cuánto muestreó de verdad, según el propio perfil."""
    r = subprocess.run(["go", "tool", "pprof", "-raw", str(archivo)], capture_output=True, text=True, encoding="utf-8", timeout=120)
    m = re.search(r"^Period: (\d+)", r.stdout, re.M)
    if r.returncode or not m:
        raise RuntimeError(f"go tool pprof: {r.stderr[-300:] or 'el perfil no dice su período'}")
    return int(m[1])


def guardar(raiz: Path, nombre: str, x: dict) -> dict:
    archivo = raiz / f"{nombre}.pb.gz"
    archivo.write_bytes(base64.b64decode(x.pop("perfil")))
    if periodo_ns(archivo) != 10**9 // x["por_segundo"]:
        raise RuntimeError(f"{nombre}: el perfil no muestreó a {x['por_segundo']} por segundo")
    p = perfil.analizar(archivo)
    return escribir(raiz, nombre, x, p["cpu_nucleos"] * p["segundos"], {f: p["funciones"].get(f"main.{f}", 0) for f in PARTES})


def escribir(raiz: Path, nombre: str, x: dict, registrada_s: float, funciones: dict[str, float]) -> dict:
    """Lo registrado contra el cgroup, y cómo lo repartió entre las tres funciones."""
    cpu_s, suma = x["cpu_cgroup_ns"] / 1e9, sum(funciones.values())
    v = x.get("vueltas") or list(PARTES.values())
    x |= {"partes_verdaderas_pct": {f: round(100 * n / sum(v), 1) for f, n in zip(PARTES, v)}, "cpu_cgroup_nucleos": round(cpu_s / x["segundos"], 4), "cpu_perfil_s": round(registrada_s, 3), "cobertura_pct": round(100 * registrada_s / cpu_s, 1),
          "partes_pct": {f: round(100 * v / suma, 1) if suma else 0.0 for f, v in funciones.items()}, "terminado": datetime.now().isoformat(timespec="seconds")}
    # Al final: si el .json está, la corrida está completa.
    (raiz / f"{nombre}.json").write_text(json.dumps(x, ensure_ascii=False, indent=1), encoding="utf-8")
    return x


def condiciones(ajenos, enchufada) -> None:
    if otros := ajenos():
        raise SystemExit(f"hay otros contenedores en marcha: {', '.join(otros)}. No los detengo. Lo ya medido quedó guardado.")
    if enchufada() != "Online":
        raise SystemExit("la PC no está enchufada. Lo ya medido quedó guardado.")


def medir(raiz: Path, combinaciones: list, hacer=correr, ajenos=ensayo.ajenos, enchufada=cola.energia) -> None:
    raiz.mkdir(parents=True, exist_ok=True)
    # Intercaladas, para que un cambio en la PC no caiga en una sola combinación.
    faltan = [(c, n) for n in range(1, CORRIDAS + 1) for c in combinaciones if not (raiz / f"{nombre(*c)}-r{n}.json").exists()]
    for i, (c, n) in enumerate(faltan, 1):
        condiciones(ajenos, enchufada)
        x = guardar(raiz, f"{nombre(*c)}-r{n}", hacer(*c))
        print(f"{datetime.now():%H:%M:%S} {i} de {len(faltan)}: {nombre(*c)}, corrida {n}: {x['cobertura_pct']} %", flush=True)


def leer(raiz: Path) -> dict[tuple, list[dict]]:
    return {c: [json.loads(a.read_text(encoding="utf-8")) for n in range(1, CORRIDAS + 1) if (a := raiz / f"{nombre(*c)}-r{n}.json").exists()] for c in SIN_CUOTA + CON_CUOTA}


# --- Los criterios -------------------------------------------------------------------------------------------

def por_que_no_sirve(rs: list[dict], partes: dict[str, float] | None = None) -> list[str]:
    """Lo que le falta a un perfil para creerle: registrar casi toda la CPU y encontrar el reparto que contó el propio programa.

    partes lo reemplaza por otro, para el control que tiene que dar que no."""
    m = [f"registró {x['cobertura_pct']} %" for x in rs if not MINIMO <= x["cobertura_pct"] <= MAXIMO]
    pesos = [x["cpu_perfil_s"] for x in rs]
    juntas = lambda valores: sum(v * p for v, p in zip(valores, pesos)) / sum(pesos) if sum(pesos) else 0
    for f in PARTES:
        dio, debe = juntas(x["partes_pct"][f] for x in rs), partes[f] if partes else juntas(x["partes_verdaderas_pct"][f] for x in rs)
        if abs(dio - debe) > TOLERANCIA:
            m.append(f"{f} dio {dio:.0f} % y es {debe:.0f} %")
    return m


def llena(x: dict) -> bool:
    return x["cpu_cgroup_nucleos"] >= r4.CUOTA_LLENA * x["cuota"]


def concluir(c: dict[tuple, list[float]]) -> str:
    """Los primeros criterios de resultados.md, sin cuota. Cada uno se exige en las 3 corridas; si no se cumple ninguno entero, no se concluye."""
    todas = lambda clave, cumple: all(cumple(x) for x in c[clave])
    if any(len(c[k]) < CORRIDAS for k in SIN_CUOTA):
        return "Faltan corridas: todavía no se concluye."
    seguido, ratos, lento = SIN_CUOTA[:3]
    # Primero, si la medida sirve. Lo demás supone que sin parar se registra casi todo.
    if todas(seguido, lambda x: x < 90):
        return "El problema es otro, del perfil o del cgroup: sin parar a 100 tampoco llega al 90 %."
    if not todas(seguido, lambda x: x >= 90):
        return "No se concluye: sin parar a 100, las corridas no coinciden."
    if todas(ratos, lambda x: x >= 90):
        return "Causa descartada: de a ratos a 100 también registra el 90 % o más."
    if todas(ratos, lambda x: 55 <= x <= 75) and todas(lento, lambda x: x >= 90):
        return "Causa confirmada en el programa chico: es el tic del kernel. Que el núcleo se pueda perfilar a 20 por segundo lo dice su propia cobertura, no esta."
    if todas(lento, lambda x: x < 90):
        return "El tic no alcanza como explicación: de a ratos a 20 tampoco llega al 90 %."
    return "No se concluye: los resultados no entran en ninguno de los criterios escritos antes."


def concluir_cuota(datos: dict[tuple, list[dict]], cuota: float) -> list[str]:
    """Qué agrega la cuota llena. Los criterios del programa con cuota, de resultados.md."""
    d = lambda f, h, c=cuota: datos[f, h, c]
    combinaciones = [(f, h) for f, h, q in CON_CUOTA if q == cuota]
    if any(len(d(f, h)) < CORRIDAS for f, h in combinaciones) or len(d("ratos", 100, None)) < CORRIDAS:
        return ["Faltan corridas: todavía no se concluye."]
    if vacias := [f"{FORMAS[f]} a {h}" for f, h in combinaciones if not all(map(llena, d(f, h)))]:
        return [f"No se concluye: la cuota no se llenó en {', '.join(vacias)}."]
    cob = lambda *k: [x["cobertura_pct"] for x in d(*k)]
    if max(cob("ratos", 100)) < min(cob("ratos", 100, None)):
        out = ["De a ratos a 100 falta más que sin cuota: se reproduce lo de la 004."]
    else:
        out = ["De a ratos a 100 no falta claramente más que sin cuota: lo de la 004 no se reproduce, y por qué con la cuota llena falta más sigue sin explicar."]
    s = cob("seguido", 100)
    out.append("La cuota sola ya hace perder muestras: pasa también sin parar." if max(s) < MINIMO else
               "La cuota sola no hace perder muestras: sin parar se registran todas." if min(s) >= MINIMO else "Sin parar a 100, las corridas no coinciden.")
    for f in FORMAS:
        mal = por_que_no_sirve(d(f, LENTA))  # solo se llega con la cuota llena en todas
        out.append(f"{FORMAS[f].capitalize()} a {LENTA}: " + (f"no sirve ({'; '.join(mal)})." if mal else "sirve."))
    return out


def por_que_no_el_nucleo(datos: dict[tuple, list[dict]], cuota: float | None) -> list[str]:
    """Vacío si a 20 por segundo el perfil sirve con esa cuota (None: sin llenarla). No depende de haber confirmado la causa."""
    m = []
    for c in [c for c in SIN_CUOTA + CON_CUOTA if c[1] == LENTA and c[2] == cuota]:
        rs = datos[c]
        mal = ["faltan corridas"] if len(rs) < CORRIDAS else por_que_no_sirve(rs) + ["la cuota no se llenó"] * bool(c[2] and not all(map(llena, rs)))
        m += [f"{nombre(*c)}: {x}" for x in mal]
    return m


# --- La prueba corta del programa ----------------------------------------------------------------------------

def guardados_de_la_004() -> list[dict]:
    """Los 18 perfiles que se sabe que están incompletos."""
    out = []
    for a in sorted((ensayo.AQUI / "resultados-004").glob("cpu-*-con-*/nucleo.pb.gz")):
        r, g = json.loads((a.parent / "resumen.json").read_text(encoding="utf-8")), perfil.analizar(a)
        out.append({"nombre": a.parent.name, "cobertura_pct": round(100 * g["cpu_nucleos"] / r["perfil"]["nucleo_durante"], 1)})
    return out


def corta(raiz: Path, hacer=correr, con_perf=None, viejos=guardados_de_la_004) -> None:
    """Con contenedores reales y las mismas reglas que la medición. Un solo problema la detiene y no se mide nada."""
    if (raiz / "corta.json").exists():
        return
    carpeta = raiz / f"corta-{datetime.now():%Y%m%d-%H%M%S}"
    carpeta.mkdir(parents=True)
    una = lambda f, h, q, s: guardar(carpeta, nombre(f, h, q), hacer(f, h, q, s))
    mal = []
    si = una("seguido", 100, None, 20)
    mal += [f"control que tiene que dar que sí (sin parar a 100): {x}" for x in por_que_no_sirve([si])]
    if not por_que_no_sirve([si], {"trabajoA": 34, "trabajoB": 33, "trabajoC": 33}):
        mal.append("control que tiene que dar que no: aceptó un reparto falso")
    v = viejos()
    if len(v) != 18 or any(x["cobertura_pct"] >= MINIMO for x in v):
        mal.append("control que tiene que dar que no: no marcó como incompletos los 18 perfiles de la 004")
    # Duran lo mismo que las 3 corridas juntas: la misma cantidad de muestras y la misma regla.
    a_20 = {q: una("ratos", LENTA, q, CORRIDAS * SEGUNDOS) for q in CUOTAS}
    mal += [f"con {q} de CPU el programa no llenó la cuota: usó {x['cpu_cgroup_nucleos']}" for q, x in a_20.items() if not llena(x)]
    x = {"carpeta": carpeta.name, "problemas": mal, "control_si": si["cobertura_pct"], "perfiles_de_la_004": v,
         # No detiene: que a 20 tampoco sirva es una respuesta de las partes 2 y 3.
         "a_20_con_cuota": {str(q): por_que_no_sirve([x]) or "sirve" for q, x in a_20.items()}, "perf": con_perf(carpeta) if con_perf else "no se probó"}
    (raiz / "corta.json" if not mal else carpeta / "corta.json").write_text(json.dumps(x, ensure_ascii=False, indent=1), encoding="utf-8")
    print(json.dumps({k: v for k, v in x.items() if k != "perfiles_de_la_004"}, ensure_ascii=False, indent=1), flush=True)
    if mal:
        raise SystemExit("la prueba corta no pasó, no se mide nada: " + "; ".join(mal))


# --- perf, la otra herramienta -------------------------------------------------------------------------------

def leer_perf(salida: str) -> tuple[int, int, int, dict[str, int]]:
    """CPU del cgroup en ns, duración en ns, y los ns que perf le dio en total y a cada función del programa."""
    cpu = [int(x) for x in re.findall(r"^cpu (\d+)$", salida, re.M)]
    hora = [round(float(x) * 1e9) for x in re.findall(r"^hora ([\d.]+)$", salida, re.M)]
    muestras = re.findall(r"^\s*(\d+)\s+[0-9a-f]+\s+(.+?)\s*$", salida, re.M)
    if len(cpu) != 2 or len(hora) != 2 or not muestras:
        raise RuntimeError(f"perf no dejó muestras: {salida[-300:]}")
    return cpu[1] - cpu[0], hora[1] - hora[0], sum(int(n) for n, _ in muestras), {f: sum(int(n) for n, s in muestras if s == f"main.{f}") for f in PARTES}


def probar_perf(carpeta: Path) -> dict:
    """Si perf anda en este kernel y mide bien el mismo programa. Informa: nunca detiene la prueba.

    Mira desde otro contenedor, con permisos de administrador sobre el kernel de Docker. cpu-clock no usa el tic ni los contadores del
    procesador, que una máquina virtual puede no tener."""
    try:
        subprocess.run(["docker", "build", "-t", PERF, "-"], input=f"FROM {ensayo.ALPINE}\nRUN apk add --no-cache perf=7.1.5-r0\n".encode(), check=True, capture_output=True, timeout=300)
        subprocess.run(["docker", "rm", "-f", IMAGEN], capture_output=True, timeout=60)
        quien = ensayo.docker("run", "-d", "--rm", "--name", IMAGEN, "--cpus", "0.25", "-e", "FORMA=ratos", "-e", "POR_SEG=0", "-e", "SEGUNDOS=90", IMAGEN).strip()
        programa = f"lee() {{ echo cpu $(cat /cg/cpuacct/docker/{quien}/cpuacct.usage); echo hora $(cut -d' ' -f1 /proc/uptime); }}; lee; sleep 40; lee"
        salida = ensayo.docker("run", "--rm", "--name", PERF, "--pid", f"container:{IMAGEN}", "--cap-add", "SYS_ADMIN", "--cap-add", "SYS_PTRACE", "--security-opt", "seccomp=unconfined",
                               "-v", "/sys/fs/cgroup:/cg:ro", PERF, "sh", "-c",
                               f'sleep 3; perf record -e cpu-clock -c 5000000 -p 1 -o /tmp/p.data -- sh -c "$0" && perf script -i /tmp/p.data -F period,ip,sym', programa, plazo=180)
        cpu, duro, total, funciones = leer_perf(salida)
        x = escribir(carpeta, "perf", {"cpu_cgroup_ns": cpu, "segundos": duro / 1e9, "cuota": 0.25}, total / 1e9, funciones)
        return {"funciona": True, "cobertura_pct": x["cobertura_pct"], "partes_pct": x["partes_pct"], "sirve": por_que_no_sirve([x]) or "sí"}
    except Exception as e:
        return {"funciona": False, "error": (getattr(e, "stderr", None) or str(e))[-400:] if not isinstance(getattr(e, "stderr", None), bytes) else e.stderr.decode("utf-8", "replace")[-400:]}
    finally:
        subprocess.run(["docker", "rm", "-f", IMAGEN, PERF], capture_output=True, timeout=60)


# --- El núcleo -----------------------------------------------------------------------------------------------

def analizar_a(por_seg: int):
    def f(archivo: Path) -> dict:
        if (ns := periodo_ns(archivo)) != 10**9 // por_seg:
            raise RuntimeError(f"muestreó cada {ns} ns y no a {por_seg} por segundo")
        return perfil.analizar(archivo)
    return f


def cobertura(r: dict) -> float:
    return round(100 * r["gasto"]["cpu_nucleos"] / r["perfil"]["nucleo_durante"], 1)


def error(partes: list[float], muestras: list[float]) -> float:
    """Cuánto puede errar el promedio de un grupo, en la misma unidad que partes: el teórico agrandado o lo que se separaron las corridas, lo mayor."""
    p = statistics.mean(partes)
    return max(CORRELACION * 1.96 * math.sqrt(p * (1 - p) / sum(muestras)), (max(partes) - min(partes)) / 2)


class Nucleo(cola.Cola):
    def corta(self, cuotas: tuple = CUOTAS) -> None:
        if (self.raiz / "corta.json").exists():
            return
        mal, dio, sin_conclusion = [], {}, {}
        # Con la hora en el nombre: si no pasa y se corrige algo, la próxima se mide de nuevo.
        hora = f"{datetime.now():%Y%m%d-%H%M%S}"
        # En la 004 faltó más con la cuota llena: se prueba la más chica de las que se van a medir, y la que no se llena.
        for cuota, por_seg in (("0.25", 100), *([(str(min(cuotas)), LENTA)] if cuotas else []), ("1.0", LENTA)):
            self.analizar = analizar_a(por_seg)
            n = f"corta-{hora}-{cuota.replace('.', '')}-{r4.CARGA_DOS}-a{por_seg}"
            try:
                dio[n] = c = cobertura(self.corrida_de_cpu(n, cuota, r4.CARGA_DOS, True, **NUCLEO_CORTA, perfil_por_seg=por_seg))
            except Detener as e:  # dos corridas que no valen
                if por_seg == 100:  # sin el control no se sabe si la regla distingue
                    raise
                sin_conclusion[f"{cuota} CPU, {r4.CARGA_DOS} ev/s"] = f"en la prueba corta, {e}"
                continue
            self.anotar(f"{n}: registró {c} %")
            if por_seg == 100 and c >= MINIMO:
                mal.append(f"control que tiene que dar que no: a 100 registró {c} %, y en la 004 fue de 44 a 46")
            if por_seg == LENTA and not MINIMO <= c <= MAXIMO:
                sin_conclusion[f"{cuota} CPU, {r4.CARGA_DOS} ev/s"] = f"en la prueba corta, {n} registró {c} %"
        if mal:
            raise Detener("el núcleo no se mide: " + "; ".join(mal))
        self.fijar()
        self.guardar("corta", {"cobertura_pct": dio, "sin_conclusion": sin_conclusion})

    def medir(self, cuotas: tuple = CUOTAS) -> dict:
        """Con 1,00 siempre. Con 0,25 y 0,50, solo si el programa chico mostró que con esa cuota el perfil sirve.

        Cada combinación es una pregunta aparte: un perfil que no sirve deja sin conclusión la suya, y se siguen midiendo las demás."""
        self.analizar = analizar_a(LENTA)
        con, sin = {}, {}
        nombre = lambda c: f"{c[0]} CPU, {c[1]} ev/s"
        corta = self.raiz / "corta.json"
        sin_conclusion = json.loads(corta.read_text(encoding="utf-8"))["sin_conclusion"] if corta.exists() else {}
        for n in (1, 2, 3):
            for cuota, carga in [c for c in [*r4.COMO_LA_003[:3], *r4.CON_Y_SIN] if c[0] == "1.0" or float(c[0]) in cuotas]:
                if nombre((cuota, carga)) in sin_conclusion:
                    continue
                pares = [(con, True), (sin, False)] if (cuota, carga) in r4.CON_Y_SIN else [(con, True)]
                for donde, con_perfil in pares if n % 2 else pares[::-1]:
                    try:
                        r = self.corrida_de_cpu(f"nucleo-{cuota.replace('.', '')}-{carga}-{'con' if con_perfil else 'sin'}-r{n}", cuota, carga, con_perfil, **NUCLEO)
                    except Detener as e:  # dos corridas que no valen
                        sin_conclusion[nombre((cuota, carga))] = str(e)
                        self.anotar(f"{e}: esa combinación queda sin conclusión y se sigue con las demás")
                        break
                    donde.setdefault((cuota, carga), []).append(r)
                    # La conclusión pide las 3 corridas de cada una: con una incompleta, medir las que le faltan no la salva.
                    if con_perfil and not MINIMO <= (c := cobertura(r)) <= MAXIMO:
                        sin_conclusion[nombre((cuota, carga))] = f"{r['nombre']} registró {c} %"
                        self.anotar(f"{r['nombre']} registró {c} %: esa combinación queda sin conclusión y se sigue con las demás")
                        break
        con, sin = ({c: rs for c, rs in x.items() if nombre(c) not in sin_conclusion} for x in (con, sin))
        if not con:
            # Con corridas que no valieron no se guarda: puede haber fallado la PC, y el mismo comando vuelve a intentar.
            if any("no valió" in x for x in sin_conclusion.values()):
                raise Detener("ninguna combinación del núcleo quedó completa: " + "; ".join(sin_conclusion.values()))
            return self.guardar("nucleo", {"sin_conclusion": sin_conclusion, "reparto": {}, "cobertura_pct": {}, "altera": {}})
        x = r4.concluir_perfil(con, sin)
        x |= {"sin_conclusion": sin_conclusion, "reparto": {nombre(c): repartir(rs) for c, rs in con.items()}}
        return self.guardar("nucleo", x | {"cobertura_pct": {r["nombre"]: cobertura(r) for rs in con.values() for r in rs}})


def repartir(rs: list[dict]) -> dict:
    """Cada grupo con su error, y si se puede decir cuál gasta más."""
    muestras = [r["gasto"]["cpu_nucleos"] * r["gasto"]["segundos"] * LENTA for r in rs]
    partes = {g: [r["gasto"]["grupos"][g]["parte"] for r in rs] for g in perfil.GRUPOS}
    grupos = {g: [round(statistics.mean(v), 4), round(error(v, muestras), 4)] for g, v in partes.items()}
    uno, dos = sorted(grupos, key=lambda g: -grupos[g][0])[:2]
    # El primero tiene que ganar en las 3 corridas, y por más que los dos errores juntos.
    gana = all(partes[uno][i] > max(v[i] for g, v in partes.items() if g != uno) for i in range(len(rs))) and grupos[uno][0] - grupos[dos][0] > grupos[uno][1] + grupos[dos][1]
    # Para qué se gasta es una cosa y en qué es otra: cuánto de todo eso son llamadas al sistema operativo.
    sistema = [sum(x["en_el_sistema"] for x in r["gasto"]["grupos"].values()) for r in rs]
    return {"muestras": round(sum(muestras)), "grupos": grupos, "gasta_mas": uno if gana else None, "en_el_sistema": [round(statistics.mean(sistema), 4), round(error(sistema, muestras), 4)]}


# --- Todo ----------------------------------------------------------------------------------------------------

def resumen(raiz: Path, del_nucleo: Path) -> str:
    datos = leer(raiz)
    num = lambda x: str(x).replace(".", ",")
    filas = ["| Forma | Cuota de CPU | Muestras por segundo | CPU según el cgroup, núcleos | Parte que registró el perfil | Reparto que dio, y el verdadero |", "|---|---|---|---|---|---|"]
    for (f, h, q), rs in datos.items():
        if rs:
            filas.append(f"| {FORMAS[f]} | {num(q) if q else 'sin'} | {h} | {' / '.join(num(r['cpu_cgroup_nucleos']) for r in rs)} | {' / '.join(num(r['cobertura_pct']) + ' %' for r in rs)} | "
                         f"{'; '.join(' / '.join(num(v) for v in r['partes_pct'].values()) for r in rs)} ({' / '.join(num(v) for v in rs[0]['partes_verdaderas_pct'].values())}) |")
    kernel = sorted({x for rs in datos.values() for r in rs for x in r["kernel"]})
    out = [*filas, "", f"Kernel que corre: {', '.join(kernel) or 'sin dato'}.", "", "**Por qué faltan muestras:** " + concluir({k: [r["cobertura_pct"] for r in rs] for k, rs in datos.items()}), ""]
    for q in CUOTAS:
        out += [f"**Con {num(q)} de CPU:**", "", *(f"- {x}" for x in concluir_cuota(datos, q)), ""]
    if (raiz / "corta.json").exists():
        out += [f"**perf en este kernel:** {json.dumps(json.loads((raiz / 'corta.json').read_text(encoding='utf-8'))['perf'], ensure_ascii=False)}", ""]
    if not (del_nucleo / "nucleo.json").exists():
        mal = por_que_no_el_nucleo(datos, None)
        return "\n".join([*out, "**El núcleo:** sin medir o sin terminar." + (f" A {LENTA} el perfil no sirve: {'; '.join(mal)}." if mal else "")])
    x = json.loads((del_nucleo / "nucleo.json").read_text(encoding="utf-8"))
    if not x["reparto"]:
        return "\n".join([*out, "**No se sabe en qué gasta CPU el núcleo, y hace falta otra herramienta.** Ninguna combinación quedó completa:", "", *(f"- Con {num(c)}: {num(m)}." for c, m in x["sin_conclusion"].items())])
    out += ["**En qué gasta CPU el núcleo,** en % de su CPU:", "", "| Cuota y carga | Muestras | " + " | ".join(g.replace("_", " ") for g in perfil.GRUPOS) + " | Gasta más | De todo eso, en el sistema operativo |", "|---|---|" + "---|" * (len(perfil.GRUPOS) + 2)]
    for c, r in x["reparto"].items():
        mas = lambda v, e: f"{num(round(100 * v, 1))} ± {num(round(100 * e, 1))}"
        out.append(f"| {num(c)} | {r['muestras']} | " + " | ".join(mas(*v) for v in r["grupos"].values()) + f" | {(r['gasta_mas'] or 'no se distingue').replace('_', ' ')} | {mas(*r['en_el_sistema'])} |")
    out += [f"\nCon {num(c)}, sin conclusión: {num(por_que)}." for c, por_que in x["sin_conclusion"].items()]
    for q in CUOTAS:
        if not any(c.startswith(f"{q} CPU") for c in (*x["reparto"], *x["sin_conclusion"])):
            out += ["", f"Con {num(q)} no se midió: el programa chico mostró que con esa cuota el perfil no sirve."]
    return "\n".join([*out, "", f"Parte que registró cada perfil: {num(min(x['cobertura_pct'].values()))} a {num(max(x['cobertura_pct'].values()))} %.",
                      "Prender el perfil cambió más del 5 %: " + (", ".join(c for c, v in x["altera"].items() if v["mas_del_5"]) or "en ninguna") + ". La parte de la CPU vale solo donde velocidad.py deja comparar."])


def todo(raiz: Path, del_nucleo: Path) -> None:
    condiciones(ensayo.ajenos, cola.energia)
    version, archivo = cola.version_del_codigo(), del_nucleo / "codigo.json"
    for a in (raiz / "codigo.json", archivo):
        if a.exists() and json.loads(a.read_text(encoding="utf-8")) != version:
            raise SystemExit(f"el código cambió desde que empezó esta medición ({a}). No se mezclan corridas de dos versiones.")
    raiz.mkdir(parents=True, exist_ok=True)
    fijar = lambda a: a.write_text(json.dumps(version, indent=1), encoding="utf-8")
    construir()
    corta(raiz, con_perf=probar_perf)
    fijar(raiz / "codigo.json")
    medir(raiz, SIN_CUOTA)
    medir(raiz, CON_CUOTA)
    datos = leer(raiz)
    if mal := por_que_no_el_nucleo(datos, None):
        print(f"El núcleo no se mide: a {LENTA} por segundo el perfil no sirve. {'; '.join(mal)}")
        return
    cuotas = tuple(q for q in CUOTAS if not por_que_no_el_nucleo(datos, q))
    del_nucleo.mkdir(parents=True, exist_ok=True)
    if (del_nucleo / "nucleo.json").exists():
        return
    ensayo.construir(solo=cola.EN_USO)
    n = Nucleo(del_nucleo, fijar=lambda: fijar(archivo))
    try:
        n.corta(cuotas)
        n.medir(cuotas)
    except Detener as e:
        n.anotar(f"== se detuvo. {e}")


def main(argv: list[str] | None = None, raiz: Path = RESULTADOS, del_nucleo: Path = DEL_NUCLEO, hacer=todo) -> None:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--resumen", action="store_true")
    if not p.parse_args(argv).resumen:
        hacer(raiz, del_nucleo)
    texto = resumen(raiz, del_nucleo)
    print("\n" + texto)
    if raiz.exists():
        (raiz / "resumen.md").write_text(texto + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
