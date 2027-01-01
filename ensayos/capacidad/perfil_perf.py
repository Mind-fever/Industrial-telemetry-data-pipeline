"""En qué gasta CPU el núcleo, con perf (docs/v2/004, resultados.md, "El perfil con perf"). Los criterios se escribieron ahí antes de medir.

    python perfil_perf.py --corta     la prueba corta con sus controles, unos 23 min
    python perfil_perf.py             las 3 combinaciones que recomiendo, unos 70 min. Necesita que la corta haya pasado
    python perfil_perf.py --todas     las 6 de la 004, unos 105 min
    python perfil_perf.py --resumen   solo lo guardado

Si se corta, el mismo comando sigue.
"""

from __future__ import annotations

import argparse
import csv
import functools
import json
import statistics
import subprocess
from datetime import datetime
from pathlib import Path

import cola
import ensayo
import perf
import perfil
import perfil_tic
import reglas_004 as r4
import velocidad
from serie import Detener

RESULTADOS = ensayo.AQUI / "resultados-004" / "perfil-perf"

# --- La prueba corta. El programa: (forma, cuota). "De a ratos" con 0,50 no va: el 1/1 no llenó la cuota.
PROGRAMA = [("fases", 0.25), ("fases", 0.5), ("fases", None), ("ratos", 0.25), ("ratos", None)]
SEGUNDOS, ANTES, DESPUES = 60, 5, 90
TOLERANCIA = 5                          # puntos, en el reparto entre las tres funciones
CORTA = {"segundos": 110, "desde": 30, "perf_s": 65}
ALTERA_CORTA = 0.10                     # son 2 corridas contra 2: el doble que la regla de la larga

# --- La medición. Con 200 muestras por segundo de CPU alcanza con 90 s.
LARGA = {"segundos": 180, "desde": 60, "perf_s": 90}
PRINCIPALES = [("1.0", 2400), ("1.0", 600)]
SEGUNDA = [("0.5", 2400)]
RESTO = [("0.25", 2400), ("0.25", 1600), ("0.5", 1600)]
MIN_POR_CORRIDA = 3.9                   # lo que ocuparon las de 180 s en la 004


def nombre(c: tuple[str, int]) -> str:
    return f"{c[0]} CPU, {c[1]} ev/s"


# --- El programa chico ---------------------------------------------------------------------------------------

def correr_programa(carpeta: Path, forma: str, cuota: float | None) -> dict:
    """perf y el perfil de Go mirando la misma corrida, para que la única diferencia sea la herramienta."""
    carpeta.mkdir(parents=True)
    borrar = lambda: subprocess.run(["docker", "rm", "-f", perfil_tic.IMAGEN, perf.IMAGEN], capture_output=True, timeout=60)
    borrar()
    try:
        ensayo.docker("run", "-d", "--name", perfil_tic.IMAGEN, *(["--cpus", str(cuota)] if cuota else []), "-e", f"FORMA={forma}", "-e", f"POR_SEG={perfil_tic.LENTA}", "-e", f"SEGUNDOS={SEGUNDOS}",
                      "-e", f"ANTES={ANTES}", "-e", f"DESPUES={DESPUES}", perfil_tic.IMAGEN)
        datos = perf.Grabacion(perfil_tic.IMAGEN, carpeta, ANTES + SEGUNDOS + SEGUNDOS // 30 + 5).cerrar()
        registro = subprocess.run(["docker", "logs", perfil_tic.IMAGEN], capture_output=True, text=True, encoding="utf-8", timeout=60)
        linea = next((x for x in registro.stdout.splitlines() if x.startswith("{")), None)
        if not linea:
            raise RuntimeError(f"el programa no escribió su resultado: {registro.stderr[-300:]}")
        x = json.loads(linea) | {"cuota": cuota, "al_lado": datos}
        (carpeta / "programa.json").write_text(json.dumps(x), encoding="utf-8")
        return x
    finally:
        borrar()


def evaluar_programa(carpeta: Path, x: dict, pprof=perfil_tic.guardar) -> dict:
    """La misma vara para las dos herramientas: registrar casi toda la CPU y dar el reparto que contó el programa."""
    ms = perf.en_la_ventana(perf.abrir(carpeta / "perf.json.gz"), x["desde_uptime"], x["hasta_uptime"])
    de_cada = {f: sum(m.ns for m in ms if f"main.{f}" in m.pila) / 1e9 for f in perfil_tic.PARTES}
    sin = sum(m.ns for m in ms if perf.problema(perf.limpia(m.pila), lambda p: False)) / max(1, sum(m.ns for m in ms))
    uno = perfil_tic.escribir(carpeta, "perf", {k: v for k, v in x.items() if k != "perfil"}, sum(m.ns for m in ms) / 1e9, de_cada)
    otro = pprof(carpeta, "pprof", dict(x))
    r = {"perf": {"cobertura_pct": uno["cobertura_pct"], "partes_pct": uno["partes_pct"], "sin_clasificar_pct": round(100 * sin, 2), "mal": perfil_tic.por_que_no_sirve([uno])},
         "pprof": {"cobertura_pct": otro["cobertura_pct"], "partes_pct": otro["partes_pct"], "mal": perfil_tic.por_que_no_sirve([otro])},
         "verdadero_pct": uno["partes_verdaderas_pct"], "cpu_nucleos": uno["cpu_cgroup_nucleos"],
         "acepta_uno_falso": not perfil_tic.por_que_no_sirve([uno], {"trabajoA": 34, "trabajoB": 33, "trabajoC": 33})}
    if r["perf"]["sin_clasificar_pct"] > perf.SIN_CLASIFICAR:
        r["perf"]["mal"].append(f"{r['perf']['sin_clasificar_pct']} % sin nombre o sin pila")
    if x["cuota"] and not perfil_tic.llena(uno):
        r["perf"]["mal"].append(f"la cuota no se llenó: usó {uno['cpu_cgroup_nucleos']}")
    return r


def concluir_programa(rs: dict[str, dict]) -> list[str]:
    """Lo que impide seguir. rs: por nombre, lo que devuelve evaluar_programa."""
    mal = [f"{n}: con perf, {m}" for n, r in rs.items() for m in r["perf"]["mal"]]
    mal += [f"{n}: aceptó un reparto falso" for n, r in rs.items() if r["acepta_uno_falso"]]
    if not any(r["pprof"]["mal"] for n, r in rs.items() if n.startswith("fases-0")):
        mal.append("control que tiene que dar que no: el perfil de Go pasó en las dos 'por fases' con cuota, y el 1/1 repartía mal")
    return mal


# --- El núcleo -----------------------------------------------------------------------------------------------

def lecturas(carpeta: Path, servicio: str) -> list[tuple[float, int]]:
    with (carpeta / "cgroup.csv").open(encoding="utf-8") as f:
        return [(float(x["uptime"]), int(x["cpu_ns"])) for x in csv.DictReader(f) if x["contenedor"] == servicio]


def gasto(carpeta: Path) -> dict:
    """El reparto de una corrida, y si se le puede creer."""
    ms = perf.abrir(carpeta / "perf.json.gz")
    x = perf.repartir(ms) | {"cobertura_pct": perf.cobertura(perf.cobertura_por_tramo(ms, lecturas(carpeta, "nucleo")))}
    # El control que tiene que dar que no: las mismas muestras, sin quién llamó a quién.
    x["sin_las_pilas_pct"] = perf.repartir([m._replace(pila=m.pila[:1]) for m in ms])["sin_clasificar_pct"]
    return x


def por_que_no_sirve(g: dict) -> str | None:
    if g["cobertura_pct"] is None:
        return "perf no cubrió ningún tramo entero del cgroup"
    if not perf.MINIMO <= g["cobertura_pct"] <= perf.MAXIMO:
        return f"registró {g['cobertura_pct']} %"
    if g["sin_clasificar_pct"] > perf.SIN_CLASIFICAR:
        return f"{g['sin_clasificar_pct']} % quedó sin nombre o sin pila"
    return None


def repartir(gs: list[dict]) -> dict:
    """Las 3 corridas juntas: cada grupo con su error, y si se puede decir cuál gasta más."""
    muestras = [g["muestras"] for g in gs]
    partes = {n: [g["grupos"][n]["parte"] for g in gs] for n in perf.GRUPOS}
    grupos = {n: [round(statistics.mean(v), 4), round(perfil_tic.error(v, muestras), 4)] for n, v in partes.items()}
    uno, dos = sorted(perfil.GRUPOS, key=lambda n: -grupos[n][0])[:2]
    # Lo que no se sabe de quién es podría ser todo del segundo: el primero tiene que ganar igual.
    duda = grupos["sin_clasificar"][0]
    gana = all(partes[uno][i] > max(v[i] for n, v in partes.items() if n not in (uno, "sin_clasificar")) for i in range(len(gs))) and \
        grupos[uno][0] - grupos[dos][0] > grupos[uno][1] + grupos[dos][1] + duda
    sistema = [sum(x["en_el_sistema"] for x in g["grupos"].values()) for g in gs]
    return {"muestras": sum(muestras), "grupos": grupos, "gasta_mas": uno if gana else None, "en_el_sistema": [round(statistics.mean(sistema), 4), round(perfil_tic.error(sistema, muestras), 4)],
            "cobertura_pct": [g["cobertura_pct"] for g in gs], "sin_clasificar_pct": [g["sin_clasificar_pct"] for g in gs], "pilas_cortadas_pct": [g["pilas_cortadas_pct"] for g in gs],
            "propias": gs[0]["propias"]}


def altera(raiz: Path, con: list[dict], sin: list[dict]) -> dict:
    """Cuánto cambian el p95 y la CPU con perf. La CPU solo se compara si la máquina anduvo parecido (metodo.md)."""
    x = {"p95": r4._dif([r4._p95(r) for r in con], [r4._p95(r) for r in sin])}
    v = velocidad.comparar([raiz / r["nombre"] for r in con], [raiz / r["nombre"] for r in sin], "persistencia")
    if any(r4.cuota(r) >= r4.CUOTA_LLENA for r in con + sin):
        return x | {"cpu": None, "por_que_no_la_cpu": "el núcleo llenó su cuota"}
    return x | ({"cpu": r4._dif([r4._cpu(r) for r in con], [r4._cpu(r) for r in sin])} if v["se_puede"] else {"cpu": None, "por_que_no_la_cpu": v["motivo"]})


def se_pasa(a: dict, tope: float) -> bool:
    return any(v is not None and abs(v) > tope for v in (a["p95"], a["cpu"]))


class Perf(cola.Cola):
    def corrida(self, n: str, c: tuple[str, int], con: bool, segundos: int, desde: int, perf_s: int) -> dict:
        def revisar(r: dict) -> list[str]:
            faltan = r4.faltan_para_la_cpu(r, False)
            if con and not faltan:
                try:
                    r["gasto"] = self.analizar(self.raiz / r["nombre"])
                except Exception as e:
                    return [f"lo de perf no se puede leer: {e}"]
            return faltan

        lado = functools.partial(perf.AlLado, mirar=("nucleo", desde, perf_s)) if con else None
        return self.una(n, "capacidad", c[1], segundos, cambios={"NUCLEO_CPU": c[0]}, paralelo=r4.LUGARES, descarte=desde, cpu_desde=desde, al_lado=lado, revisar=revisar)

    def corta(self, hora: str) -> dict:
        """Con 1,00: a 2.400, dos con perf y dos sin, alternadas; a 600, una con perf."""
        rs = {}
        for n, c, con in (("2400-con-1", PRINCIPALES[0], True), ("2400-sin-1", PRINCIPALES[0], False), ("2400-sin-2", PRINCIPALES[0], False), ("2400-con-2", PRINCIPALES[0], True), ("600-con-1", PRINCIPALES[1], True)):
            rs[n] = self.corrida(f"corta-{hora}-{n}", c, con, **CORTA)
        return rs

    def medir(self, combinaciones: list, sin_conclusion: dict) -> dict:
        con, sin, sin_conclusion = {}, {}, dict(sin_conclusion)
        # Primero las que importan, enteras. Adentro de cada tanda van intercaladas, para que un cambio de la PC no caiga en una sola.
        for tanda in (PRINCIPALES, SEGUNDA, RESTO):
            for i in (1, 2, 3):
                for c in tanda:
                    if c not in combinaciones or nombre(c) in sin_conclusion:
                        continue
                    pares = [(con, True), (sin, False)] if c in r4.CON_Y_SIN else [(con, True)]
                    for donde, con_perf in pares if i % 2 else pares[::-1]:
                        try:
                            r = self.corrida(f"{c[0].replace('.', '')}-{c[1]}-{'con' if con_perf else 'sin'}-r{i}", c, con_perf, **LARGA)
                            mal = por_que_no_sirve(r["gasto"]) if con_perf else None
                        except Detener as e:  # dos corridas que no valen
                            mal = str(e)
                        else:
                            donde.setdefault(c, []).append(r)
                        if mal:
                            sin_conclusion[nombre(c)] = mal
                            self.anotar(f"{nombre(c)}: {mal}. Queda sin conclusión y se sigue con las demás")
                            break
        x = {"sin_conclusion": sin_conclusion, "reparto": {}, "altera": {}}
        for c, rs in con.items():
            if nombre(c) not in sin_conclusion:
                x["reparto"][nombre(c)] = repartir([r["gasto"] for r in rs])
                if c in sin:
                    x["altera"][nombre(c)] = (a := altera(self.raiz, rs, sin[c])) | {"mas_del_5": se_pasa(a, r4.ALTERA)}
        return x


def concluir_nucleo(raiz: Path, rs: dict[str, dict]) -> dict:
    """Qué combinaciones se pueden medir con perf, y qué detiene todo."""
    gs = {n: r["gasto"] for n, r in rs.items() if "gasto" in r}
    detiene = [f"{n}: sin las pilas solo marca el {g['sin_las_pilas_pct']} % como sin clasificar, y tiene que dar que no" for n, g in gs.items() if g["sin_las_pilas_pct"] <= perf.SIN_CLASIFICAR]
    sin = {}
    for c, quienes in zip(PRINCIPALES, (("2400-con-1", "2400-con-2"), ("600-con-1",))):
        if mal := [f"{n}: {m}" for n in quienes if (m := por_que_no_sirve(gs[n]))]:
            sin[nombre(c)] = "en la prueba corta, " + "; ".join(mal)
    a = altera(raiz, [rs["2400-con-1"], rs["2400-con-2"]], [rs["2400-sin-1"], rs["2400-sin-2"]])
    if se_pasa(a, ALTERA_CORTA):
        detiene.append(f"perf altera al núcleo más del 10 %: {a}")
    if len(sin) == len(PRINCIPALES):
        detiene.append("perf no sirve en ninguna de las dos combinaciones de 1,00")
    return {"detiene": detiene, "sin_conclusion": sin, "altera": a, "nucleo": {n: {k: v for k, v in g.items() if k != "propias"} for n, g in gs.items()}}


# --- Todo ----------------------------------------------------------------------------------------------------

def preparar(raiz: Path) -> None:
    perfil_tic.condiciones(ensayo.ajenos, cola.energia)
    version, archivo = cola.version_del_codigo(), raiz / "codigo.json"
    if archivo.exists() and json.loads(archivo.read_text(encoding="utf-8")) != version:
        raise SystemExit(f"el código cambió desde la prueba corta ({archivo}). No se mezclan corridas de dos versiones.")
    raiz.mkdir(parents=True, exist_ok=True)
    perf.construir()
    perfil_tic.construir()
    ensayo.construir(solo=cola.EN_USO)


def corta(raiz: Path, programa=correr_programa, evaluar=evaluar_programa, cola_del_nucleo=Perf) -> dict:
    """Termina siempre con un veredicto escrito. Con un solo control mal, no se mide."""
    if (raiz / "corta.json").exists():
        return json.loads((raiz / "corta.json").read_text(encoding="utf-8"))
    hora = f"{datetime.now():%Y%m%d-%H%M%S}"
    x: dict = {"pasa": False, "hora": hora, "detiene": [], "sin_conclusion": {}, "programa": {}}
    try:
        for forma, cuota in PROGRAMA:
            n = f"{forma}-{cuota or 'sin'}"
            carpeta = raiz / f"corta-{hora}-programa-{n}"
            x["programa"][n] = r = evaluar(carpeta, programa(carpeta, forma, cuota))
            print(f"{datetime.now():%H:%M:%S} {n}: perf {r['perf']['mal'] or 'bien'}, perfil de Go {r['pprof']['mal'] or 'bien'}", flush=True)
        x["detiene"] = concluir_programa(x["programa"])
        if not x["detiene"]:
            n = cola_del_nucleo(raiz, analizar=gasto)
            x |= concluir_nucleo(raiz, n.corta(hora))
    except (Detener, Exception) as e:
        x["detiene"] = [*x["detiene"], f"se cortó: {e or type(e).__name__}"]
    x["pasa"] = not x["detiene"]
    destino = raiz / ("corta.json" if x["pasa"] else f"corta-{hora}-no-paso.json")
    destino.write_text(json.dumps(x, ensure_ascii=False, indent=1), encoding="utf-8")
    return x


def resumen_corta(x: dict) -> str:
    num = lambda v: str(v).replace(".", ",")
    partes = lambda d: " / ".join(num(v) for v in d.values())
    out = [f"PERFIL DEL NÚCLEO CON PERF: {'los controles pasaron' if x['pasa'] else 'NO PASÓ. ' + '; '.join(x['detiene'])}", "",
           "| Programa, cuota | Reparto verdadero | perf: registró y repartió | Sin clasificar | Perfil de Go: registró y repartió |", "|---|---|---|---|---|"]
    for n, r in x["programa"].items():
        fila = lambda h: f"{num(r[h]['cobertura_pct'])} %, {partes(r[h]['partes_pct'])}: {'no sirve' if r[h]['mal'] else 'bien'}"
        out.append(f"| {num(n)} | {partes(r['verdadero_pct'])} | {fila('perf')} | {num(r['perf']['sin_clasificar_pct'])} % | {fila('pprof')} |")
    for n, g in x.get("nucleo", {}).items():
        out.append(f"Núcleo {n}: perf registró {num(g['cobertura_pct'])} %. Sin nombre {num(g['sin_nombre_pct'])} %, sin pila {num(g['sin_pila_pct'])} % (se admite 5 entre las dos). Cortadas pero clasificadas: {num(round(g['pilas_cortadas_pct'] - g['sin_clasificar_pct'], 2))} %.")
    if a := x.get("altera"):
        out.append(f"Con perf, el p95 cambió {r4.pct(a['p95'])} y la CPU del núcleo " + (r4.pct(a["cpu"]) if a["cpu"] is not None else f"no se puede comparar ({num(a['por_que_no_la_cpu'])})") + ".")
    out += [f"Sin conclusión: {num(c)}, {num(m)}." for c, m in x["sin_conclusion"].items()]
    return "\n".join(out)


def resumen(raiz: Path) -> str:
    if not (raiz / "nucleo.json").exists():
        return "El núcleo con perf está sin medir."
    x = json.loads((raiz / "nucleo.json").read_text(encoding="utf-8"))
    num = lambda v: str(v).replace(".", ",")
    mas = lambda v: f"{num(round(100 * v[0], 1))} ± {num(round(100 * v[1], 1))}"
    out = ["**En qué gasta CPU el núcleo, según perf,** en % de su CPU:", "", "| Cuota y carga | Muestras | " + " | ".join(g.replace("_", " ") for g in perf.GRUPOS) + " | Gasta más | De todo eso, en el kernel | Registró | Pilas cortadas |",
           "|---|---|" + "---|" * (len(perf.GRUPOS) + 4)]
    for c, r in x["reparto"].items():
        out.append(f"| {num(c)} | {r['muestras']} | " + " | ".join(mas(v) for v in r["grupos"].values()) + f" | {(r['gasta_mas'] or 'no se distingue').replace('_', ' ')} | {mas(r['en_el_sistema'])} | "
                   f"{' / '.join(num(v) for v in r['cobertura_pct'])} % | {' / '.join(num(v) for v in r['pilas_cortadas_pct'])} % |")
    out += ["", *(f"- Con {num(c)}, sin conclusión: {num(m)}." for c, m in x["sin_conclusion"].items())]
    for c, a in x["altera"].items():
        out.append(f"- Con {num(c)}, perf cambió el p95 {r4.pct(a['p95'])} y la CPU " + (r4.pct(a["cpu"]) if a["cpu"] is not None else f"no se puede comparar ({num(a['por_que_no_la_cpu'])})") + (". Es más del 5 %: el reparto es del núcleo con perf encima." if a["mas_del_5"] else "."))
    return "\n".join(out)


def main(argv: list[str] | None = None, raiz: Path = RESULTADOS) -> bool:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    for x in ("--corta", "--todas", "--resumen"):
        p.add_argument(x, action="store_true")
    a = p.parse_args(argv)
    if a.resumen:
        print(resumen(raiz))
        return True
    if a.corta:
        preparar(raiz)
        x = corta(raiz)
        if x["pasa"]:
            (raiz / "codigo.json").write_text(json.dumps(cola.version_del_codigo(), indent=1), encoding="utf-8")
        print("\n" + resumen_corta(x), flush=True)
        return x["pasa"]
    if not (raiz / "corta.json").exists():
        raise SystemExit("la prueba corta no pasó o no se corrió: python perfil_perf.py --corta")
    preparar(raiz)
    n = Perf(raiz, analizar=gasto)
    x = n.medir([*PRINCIPALES, *SEGUNDA, *(RESTO if a.todas else [])], json.loads((raiz / "corta.json").read_text(encoding="utf-8"))["sin_conclusion"])
    (raiz / "nucleo.json").write_text(json.dumps(x, ensure_ascii=False, indent=1), encoding="utf-8")
    print("\n" + resumen(raiz))
    return True


if __name__ == "__main__":
    main()
