"""Por qué se frenó NATS (docs/v2/005). Los criterios están en la spec, escritos antes de medir.

    python freno.py --corta      los controles, unos 28 min. Con uno solo mal, no se mide la noche
    python freno.py --noche 1    elegir la memoria baja, 3 corridas sin perf, y los bloques 1 a 11
    python freno.py --noche 2    dos controles otra vez, y los bloques hasta el 22
    python freno.py --resumen    la conclusión. Con menos de 22 bloques hay que agregar --final: después de mirar no se mide más

Entre las dos noches solo dice cuántas corridas valen. Lo que pasó en cada una queda guardado sin mostrarse.
"""

from __future__ import annotations

import argparse
import contextlib
import functools
import gzip
import io
import json
import subprocess
import time
import traceback
from datetime import datetime, timedelta
from pathlib import Path

import cola
import ensayo
import perf
import perfil_tic
import reglas_004 as r4
import reglas_005 as r5
import velocidad
from serie import Detener

RESULTADOS = ensayo.AQUI / "resultados-005"
CARGA, LARGA = 2400, 600
NATS = f"{ensayo.PROYECTO}-nats-1"
CPU_DE_NATS = 0.5
CANDIDATAS = ["144", "129", "115"]           # GOMEMLIMIT en MiB, con el contenedor en 192
BLOQUES, POR_NOCHE = 22, 11
MIN_POR_BLOQUE = 36                          # 3 corridas de 10 minutos con su arranque, su comparación y lo que tarda perf en escribir
HORAS_POR_NOCHE = 8
NO_DESPUES_DE = datetime(2027, 1, 4)         # el 4/1 no se mide
CARGADOR = f"{ensayo.PROYECTO}-testigo-carga"
# Cuándo se hace cada cosa en los controles, en segundos.
FRENO_EN, FRENO_DURA, FRENO_CPU, AL_DIA = 330, 12, 0.1, 30   # después del freno, lo que puede tardar en ponerse al día
CARGA_EN, CARGA_DURA = 170, 20


def cambios(memoria: str, nucleo: str = "0.5") -> dict[str, str]:
    """memoria: '384', '192' o el GOMEMLIMIT de la baja, que deja el contenedor en 192."""
    limite = {"384": "345", "192": "172"}.get(memoria, memoria)
    return {"NUCLEO_CPU": nucleo, "NATS_MEMORIA": "384m" if memoria == "384" else "192m", "NATS_GOMEMLIMIT": f"{limite}MiB"}


def cpu_de_nats(cuota: float):
    def poner_cpu() -> None:
        ensayo.docker("update", "--cpus", str(cuota), NATS)
    return poner_cpu


def cargar_la_maquina() -> None:
    """Un proceso sin parar por cada procesador que ve Docker. Es la máquina lenta a propósito: no toca a NATS ni el plan de energía."""
    subprocess.run(["docker", "rm", "-f", CARGADOR], capture_output=True, timeout=60)
    ensayo.docker("run", "-d", "--rm", "--name", CARGADOR, "--network", "none", ensayo.ALPINE, "sh", "-c",
                  f"for i in $(seq $(nproc)); do timeout {CARGA_DURA} sh -c 'while :; do :; done' & done; wait")


def guardar_varz(carpeta: Path):
    def hilos_de_nats() -> None:
        v = ensayo.leer_json(ensayo.JSZ.replace("/jsz?streams=1", "/varz"))
        (carpeta / "varz.json").write_text(json.dumps({k: v.get(k) for k in ("version", "go", "gomaxprocs", "gomemlimit", "cores", "mem")}), encoding="utf-8")
    return hilos_de_nats


class Freno(cola.Cola):
    callado = False

    def __init__(self, *a, **k):
        super().__init__(*a, **k)
        self.ya: dict[str, dict] = {}
        self.errores = 0            # de ejecución, seguidos
        self.no_empezo: dict[str, str] = {}

    def anotar(self, texto: str) -> None:
        if self.callado:
            for e in ("sostiene", "falla"):
                nombre, hay, _ = texto.partition(f": {e}")
                if hay:
                    texto = f"{nombre}: terminó"
        super().anotar(texto)

    def una_vez(self, nombre: str, cambio: dict[str, str], segundos: int, con: bool = True, acciones=(), **kw) -> dict:
        """Una corrida evaluada. No se repite: si no vale o se cortó, se informa y queda así.

        La única excepción es la que falló antes de empezar a enviar: no hay nada que se haya podido ver. Se guarda aparte y se intenta una vez más."""
        carpeta = self.raiz / nombre
        if not (carpeta / "resumen.json").exists() and not carpeta.exists():
            self.condiciones()
            # perf empieza con la corrida y termina antes que ella, para poder leer los nombres con NATS vivo.
            empezo = []
            crear = functools.partial(perf.AlLado, mirar=("nats", 2, segundos - 6) if con else None, testigo=True, registro_de="nats" if con else None,
                                     acciones=[(10, guardar_varz(carpeta)), *acciones])

            def lado(*a):           # lo llama ensayo.correr apenas arranca el generador
                empezo.append(1)
                return crear(*a)
            lado.keywords, lado.empezo = crear.keywords, empezo
            pantalla = contextlib.redirect_stdout(io.StringIO()) if self.callado else contextlib.nullcontext()
            try:
                with pantalla:
                    self.correr(nombre, "capacidad", CARGA, segundos, cambios=cambio | ({"NATS_GODEBUG": "gctrace=1"} if con else {}), paralelo=r4.LUGARES, al_lado=lado, raiz=self.raiz, **kw)
                self.guardar_energia(carpeta)
                self.errores = 0
            except Exception:
                self.errores += 1
                carpeta.mkdir(parents=True, exist_ok=True)
                (carpeta / "error.txt").write_text(traceback.format_exc(), encoding="utf-8")
                if not empezo:
                    self.no_empezo[nombre] = r4.ultima_linea(carpeta / "error.txt")
                    carpeta.rename(self.raiz / f"{nombre}-sin-empezar-{datetime.now():%H%M%S%f}")
                    if self.errores < 2:
                        return self.una_vez(nombre, cambio, segundos, con, acciones, **kw)
                # De noche nadie mira: si algo está roto, seguir gastaría todas las corridas sin medir ninguna.
                if self.callado and self.errores >= 2:
                    raise Detener("dos errores seguidos: la noche se detiene. El mismo comando sigue desde acá") from None
        x = self.evaluada(nombre)
        self.anotar(f"{nombre}: {'vale' if x['vale'] else 'no vale. ' + '; '.join(x['motivos'])}")
        return x

    def evaluada(self, nombre: str) -> dict:
        carpeta = self.raiz / nombre
        no = lambda por_que: {"nombre": nombre, "vale": False, "motivos": [por_que], "frenos": [], "estado": "no vale", "sin_memoria": False}
        if (carpeta / "error.txt").exists():
            return no(r4.ultima_linea(carpeta / "error.txt"))
        if not (carpeta / "resumen.json").exists():
            return no("se cortó a la mitad" if carpeta.exists() else f"no llegó a empezar: {self.no_empezo.get(nombre, 'no se corrió')}")
        if nombre in self.ya:       # lo guardado no cambia
            return self.ya[nombre]
        try:
            x = r5.evaluar(carpeta)
        except Exception as e:
            return no(f"no se puede leer lo guardado: {type(e).__name__}: {e}")
        r = r4.con_energia(r5.leer_json(carpeta / "resumen.json"), carpeta)
        if r["estado"] == "no vale" and x["estado"] != "no vale":
            x |= {"vale": False, "motivos": [*x["motivos"], r["motivos"][0]]}
        self.ya[nombre] = x
        return x

    # --- Los controles

    def control_freno(self, n: str) -> dict:
        x = self.una_vez(n, cambios("192"), 390, acciones=[(FRENO_EN, cpu_de_nats(FRENO_CPU)), (FRENO_EN + FRENO_DURA, cpu_de_nats(CPU_DE_NATS))], evento_de_mas=True)
        return ver_freno(x, r5.leer_json(self.raiz / n / "resumen.json").get("control_evento_de_mas") if x["vale"] else None)

    def control_sana(self, n: str) -> dict:
        return ver_sana(self.una_vez(n, cambios("192", "1.0"), 215, acciones=[(CARGA_EN, cargar_la_maquina)]))

    def controles(self, hora: str) -> dict:
        n = lambda x: f"corta-{hora}-{x}"
        c = {"freno por CPU": self.control_freno(n("freno-cpu")), "cuota llena y sana": self.control_sana(n("cuota-llena"))}
        viva = self.una_vez(n("memoria-viva"), cambios("384"), LARGA)
        c["memoria viva"] = ver_viva(viva)
        prediccion, limite = None, None
        if viva.get("memoria"):
            # Se guarda antes de probar ninguna de las memorias bajas.
            prediccion = {"hora": datetime.now().isoformat(timespec="seconds"), "con": viva["memoria"], "limites": r5.predecir(viva["memoria"])}
            limite = mitad_de_la_viva(self.raiz / n("memoria-viva"), viva)
        if limite:
            c["recolector provocado"] = ver_provocado(self.una_vez(n("recolector"), cambios(str(limite)), 180)) | {"gomemlimit": limite}
        else:
            c["recolector provocado"] = {"mal": ["no se corrió: falta la memoria viva"]}
        return {"controles": c, "prediccion": prediccion}

    # --- La noche

    def noche(self, cual: int, ahora=datetime.now) -> None:
        self.callado = True
        corta = self.leer("corta")
        fin = min(ahora() + timedelta(hours=HORAS_POR_NOCHE), NO_DESPUES_DE)
        entra = lambda minutos: ahora() + timedelta(minutes=minutos) <= fin
        if cual == 2:
            hora = f"{ahora():%Y%m%d-%H%M%S}"
            mal = []
            for control, n in ((self.control_freno, f"noche2-{hora}-freno-cpu"), (self.control_sana, f"noche2-{hora}-cuota-llena")):
                x = control(n)
                # Se repite solo si la corrida no valió. Si valió y el control dio mal, es que dio mal.
                mal += (x if self.evaluada(n)["vale"] else control(f"{n}-2"))["mal"]
            if mal:
                raise Detener("los controles de la segunda noche no pasaron: " + "; ".join(mal))
        baja = self.elegir(entra)
        memorias = [baja, "192", "384"] if baja else ["192", "384"]
        for b in range(1, (POR_NOCHE if cual == 1 else BLOQUES) + 1):
            if all((self.raiz / f"bloque{b:02}-{m}").exists() for m in memorias):
                continue
            if not entra(MIN_POR_BLOQUE + (12 if b <= 3 else 0)):
                self.anotar(f"el bloque {b} no entra en el tiempo de esta noche")
                break
            giro = b % len(memorias)
            for m in memorias[giro:] + memorias[:giro]:
                # Las 3 primeras de 192 llevan al lado una sin perf ni registro, alternando cuál va antes.
                sin = functools.partial(self.una_vez, f"sin-perf-r{b}", cambios("192"), LARGA, con=False) if m == "192" and b <= 3 else None
                if sin and b % 2 == 0:
                    sin()
                if m == baja and self.muertes(baja) >= 2:
                    self.anotar(f"bloque{b:02}-{m}: no se corre, NATS ya se quedó dos veces sin memoria")
                else:
                    self.una_vez(f"bloque{b:02}-{m}", cambios(m), LARGA)
                if sin and b % 2:
                    sin()
        completos = self.bloques(memorias)
        self.anotar(f"bloques completos: {len(completos)} de {BLOQUES}")

    def elegir(self, entra) -> str | None:
        """La primera que se frene. Estas corridas no cuentan para el resultado, así que una que no vale se repite una vez."""
        if (self.raiz / "baja.json").exists():
            return self.leer("baja")["baja"]
        elegida, sin_saber = None, []
        for m in CANDIDATAS:
            if not entra(24):
                raise Detener("no queda tiempo para elegir la memoria baja")
            x = self.una_vez(f"elige-{m}", cambios(m), LARGA)
            if not x["vale"]:
                x = self.una_vez(f"elige-{m}-2", cambios(m), LARGA)
            if x["vale"] and x["frenos"]:
                elegida = m
                break
            sin_saber += [] if x["vale"] else [m]
        (self.raiz / "baja.json").write_text(json.dumps({"baja": elegida, "no_valieron": sin_saber}), encoding="utf-8")
        self.anotar(f"memoria baja: {elegida or 'ninguna se frenó'}")
        return elegida

    def muertes(self, m: str) -> int:
        """Cuántas corridas de un bloque terminaron con NATS sin memoria. No es un freno."""
        return sum(r5.leer_json(a)["contenedores"]["nats"]["sin_memoria"] for a in self.raiz.glob(f"bloque*-{m}/resumen.json"))

    def bloques(self, memorias: list[str]) -> list[dict[str, dict]]:
        """Los que tienen todas sus corridas y valen. Una que no vale saca de la comparación a su bloque entero.

        Si la baja se abandonó, la que falta o no vale no arrastra a las otras dos."""
        out = []
        baja = next((m for m in memorias if m not in ("192", "384")), None)
        abandonada = baja is not None and self.muertes(baja) >= 2
        for b in range(1, BLOQUES + 1):
            # La que no existe da que no vale.
            xs = {m: self.evaluada(f"bloque{b:02}-{m}") for m in memorias}
            if abandonada and not xs[baja]["vale"]:
                del xs[baja]
            if all(x["vale"] for x in xs.values()):
                out.append({m if m in ("192", "384") else "baja": x for m, x in xs.items()})
        return out


# --- Qué tiene que dar cada control --------------------------------------------------------------------------

def _siempre(x: dict) -> list[str]:
    return [] if x["vale"] else [f"la corrida no vale: {m}" for m in x["motivos"]]


def ver_freno(x: dict, de_mas: dict | None) -> dict:
    """Uno que tiene que dar que no: un freno de verdad, que no causó el recolector."""
    mal, visto = _siempre(x), {"frenos": x["frenos"]}
    if not mal:
        adentro = [f for f in x["frenos"] if f["al"] >= FRENO_EN and f["de"] <= FRENO_EN + FRENO_DURA + AL_DIA]
        if not adentro:
            mal.append("no se vio el freno provocado")
        if len(x["frenos"]) > len(adentro):
            mal.append("hubo otro freno, fuera del provocado")
        mal += [f"del freno provocado por CPU dijo: {f['dictamen']}" for f in adentro if f["dictamen"] != "no fue el recolector"]
        if de_mas != {"faltan": 1, "sobran": 0, "valor_distinto": 0}:
            mal.append(f"esperando un evento que nunca se envió, la comparación dio {de_mas}")
    return {"mal": mal, **visto, "evento_de_mas": de_mas, "hilos": x.get("hilos")}


def ver_sana(x: dict) -> dict:
    """Cuota llena sin freno, y después la máquina cargada a propósito: el testigo la tiene que ver."""
    mal, visto = _siempre(x), {}
    if not mal:
        antes = [t for t in x["tramos"] if t["al"] <= CARGA_EN]
        cargados = [t for t in x["tramos"] if t["de"] >= CARGA_EN + 1 and t["al"] <= CARGA_EN + CARGA_DURA]
        us = [t["testigo_us"] for t in antes if t["testigo_us"]]
        visto = {"llenos": sum(t["clase"] == "cuota llena sin efecto" for t in antes), "de": len(antes), "recolector_pct": _juntos(antes), "testigo_us": [round(min(us)), round(max(us))] if us else None,
                 "testigo_con_carga_us": [t["testigo_us"] for t in cargados], "lentos_sin_carga": sum(r5.maquina_lenta(u, us) or False for u in us)}
        if any(t["clase"] == "freno" for t in antes):
            mal.append("hubo un freno donde no tenía que haber")
        if not visto["llenos"]:
            mal.append("NATS no llenó su cuota: no es el caso que había que probar")
        if visto["recolector_pct"] >= r5.RECOLECTOR:
            mal.append(f"sin freno, el recolector ya gastaba el {visto['recolector_pct']} %: la regla del 40 no separa")
        if not any(r5.maquina_lenta(t["testigo_us"], us) for t in cargados):
            mal.append("el testigo no vio la máquina lenta a propósito")
        # Si la carga llegó a frenar a NATS, no se le puede cargar al recolector.
        mal += [f"con la máquina cargada, de un freno dijo: {f['dictamen']}" for f in x["frenos"] if f["dictamen"].startswith("recolector")]
    return {"mal": mal, **visto, "hilos": x.get("hilos")}


def _juntos(ts: list[dict]) -> float:
    cpu = sum(t["cpu_ns"] for t in ts)
    return round(sum(t["recolector"]["total"] * t["cpu_ns"] for t in ts) / cpu, 1) if cpu else 0.0


def ver_viva(x: dict) -> dict:
    mal = _siempre(x)
    m = x.get("memoria")
    if not mal:
        if x["frenos"]:
            mal.append("con 384 MiB hubo un freno")
        if not m:
            mal.append("no se pudo leer la memoria viva")
        elif m["limite_en_pct"] > 5:
            mal.append(f"con 384 MiB el límite actuó en el {m['limite_en_pct']} % de las pasadas")
    return {"mal": mal, "memoria": m, "hilos": x.get("hilos")}


def mitad_de_la_viva(carpeta: Path, x: dict) -> int | None:
    """La mitad de la memoria viva que NATS tenía a los 2 minutos."""
    r = r5.leer_json(carpeta / "resumen.json")
    with gzip.open(carpeta / "nats-entero.log.gz", "rt", encoding="utf-8", errors="replace") as f:
        ps = r5.leer_registro(f.read(), r["al_lado"]["perf"]["proceso_desde"])
    t = next((t for t in x["tramos"] if t["al"] >= 120), None)
    vivas = [p["viva_mb"] for p in ps if t and p["desde"] <= t["uptime"][1]]
    return max(1, round(vivas[-1] / 2)) if vivas else None


def ver_provocado(x: dict) -> dict:
    """El que tiene que dar que sí: el recolector trabajando sin parar."""
    mal, visto = _siempre(x), {}
    if not mal:
        ts = [t for t in x["tramos"] if t["de"] >= 60]
        visto = {"recolector_pct": _juntos(ts), "limite": sum(t["limite"] for t in ts), "de": len(ts), "frenos": len(x["frenos"]), "dictamenes": [f["dictamen"] for f in x["frenos"]]}
        if visto["recolector_pct"] < r5.RECOLECTOR:
            mal.append(f"el recolector gastó el {visto['recolector_pct']} %, y tenía que ser 40 o más")
        if visto["limite"] <= len(ts) / 2:
            mal.append("el registro no muestra al límite actuando")
    return {"mal": mal, **visto}


# --- Todo ----------------------------------------------------------------------------------------------------

def construir() -> None:
    perf.construir()
    subprocess.run(["docker", "build", "-t", perf.TESTIGO, "--build-arg", "COMPONENTE=testigo-velocidad", str(ensayo.REPO)], check=True)
    ensayo.construir(solo=cola.EN_USO)


def preparar(raiz: Path) -> None:
    perfil_tic.condiciones(ensayo.ajenos, cola.energia)
    version, archivo = cola.version_del_codigo(), raiz / "codigo.json"
    if archivo.exists() and json.loads(archivo.read_text(encoding="utf-8")) != version:
        raise SystemExit(f"el código cambió desde la prueba corta ({archivo}). No se mezclan corridas de dos versiones.")
    raiz.mkdir(parents=True, exist_ok=True)
    construir()


def probar_testigo(carpeta: Path) -> dict:
    """La máquina quieta 25 s, y cargada 20."""
    carpeta.mkdir(parents=True)
    soltar = lambda: subprocess.run(["docker", "rm", "-f", perf.TESTIGO, CARGADOR], capture_output=True, timeout=60)
    soltar()
    try:
        ensayo.docker("run", "-d", "--name", perf.TESTIGO, "--network", "none", perf.TESTIGO)
        t = time.monotonic()
        time.sleep(25)
        cargar_la_maquina()
        cargada = time.monotonic() - t
        time.sleep(CARGA_DURA)
        (carpeta / "testigo.jsonl").write_text(ensayo.docker("logs", perf.TESTIGO), encoding="utf-8")
    finally:
        soltar()
    return ver_testigo(perf.leer_testigo(carpeta), cargada)


def ver_testigo(lineas: list[dict], cargada: float) -> dict:
    """cargada: segundos desde que arrancó el testigo hasta que empezó la carga. La primera línea sale a los 2."""
    if len(lineas) < 30:
        return {"mal": [f"el testigo escribió {len(lineas)} líneas y tenían que ser más de 30"]}
    arranco, gasta = lineas[0]["uptime"] - 2, perf.gasto_del_testigo(lineas)
    de_a_5 = lambda desde, n: [u for i in range(n) if (u := perf.testigo_en(lineas, arranco + desde + 5 * i, arranco + desde + 5 * i + 5))]
    quieta, con_carga = de_a_5(1, 4), de_a_5(cargada + 1, 3)
    mal = [] if gasta <= perf.TESTIGO_GASTA else [f"el testigo gastó {gasta} núcleos"]
    if not any(r5.maquina_lenta(u, quieta) for u in con_carga):
        mal.append(f"el testigo no ve la máquina cargada: {quieta} µs quieta y {con_carga} cargada")
    return {"mal": mal, "quieta_us": quieta, "con_carga_us": con_carga, "gasta": gasta}


def corta(raiz: Path, c: Freno, probar=probar_testigo) -> dict:
    """Corre los controles con el sistema aunque uno falle: así se ve todo de una vez. Con uno solo mal, la noche no se mide."""
    if (raiz / "corta.json").exists():
        return r5.leer_json(raiz / "corta.json")
    hora = f"{datetime.now():%Y%m%d-%H%M%S}"
    try:
        # Un minuto, sin el middleware. Si el testigo no ve ni esto, lo demás no se puede usar y no vale la pena gastar media hora.
        solo = probar(raiz / f"corta-{hora}-testigo")
        x = {"controles": {"testigo solo": solo}, "prediccion": None} if solo["mal"] else c.controles(hora)
        x["controles"] = {"testigo solo": solo} | x["controles"]
    except (SystemExit, Exception) as e:
        x = {"controles": {"toda la prueba": {"mal": [f"se cortó: {e or type(e).__name__}"]}}, "prediccion": None}
    x |= {"hora": hora, "pasa": not any(v["mal"] for v in x["controles"].values())}
    (raiz / ("corta.json" if x["pasa"] else f"corta-{hora}-no-paso.json")).write_text(json.dumps(x, ensure_ascii=False, indent=1), encoding="utf-8")
    return x


def resumen_corta(x: dict) -> str:
    num = lambda v: str(v).replace(".", ",")
    out = [f"005, POR QUÉ SE FRENÓ NATS: {'los controles pasaron' if x['pasa'] else 'NO PASÓ'}", ""]
    for n, v in x["controles"].items():
        out.append(f"- {n}: " + ("bien" if not v["mal"] else "MAL. " + num("; ".join(v["mal"]))))
    c = x["controles"]
    for f in c.get("freno por CPU", {}).get("frenos", []):
        out.append(f"  Freno por CPU, de {num(f['de'])} a {num(f['al'])} s: recolector {num(f['recolector']['total'])} % (sano {num(f['recolector_sano'])} %), testigo {f['testigo_us']} µs (sano {f['testigo_sano_us']}): {f['dictamen']}.")
    if "recolector_pct" in (s := c.get("cuota llena y sana", {})):
        out.append(f"  Cuota llena y sana: {s['llenos']} de {s['de']} tramos llenos, recolector {num(s['recolector_pct'])} %. Testigo de {s['testigo_us'][0] if s['testigo_us'] else '?'} a {s['testigo_us'][1] if s['testigo_us'] else '?'} µs, y {s['testigo_con_carga_us']} con la máquina cargada.")
    if "recolector_pct" in (s := c.get("recolector provocado", {})):
        out.append(f"  Recolector provocado, con GOMEMLIMIT en {s['gomemlimit']} MiB: gastó el {num(s['recolector_pct'])} %. " +
                   ("NATS se frenó." if s["frenos"] else "**NATS no se frenó:** el recolector sin parar no alcanza para frenarlo. Es la hipótesis la que queda en duda: decidí si vale la pena la noche."))
    if h := {tuple(v["hilos"]) for v in c.values() if v.get("hilos")}:
        hilos = sorted({n for t in h for n in t})
        out.append(f"  Hilos de Go de NATS, según su monitoreo y su registro: {', '.join(map(str, hilos))}." + (" **No coinciden:** hay que mirar por qué." if len(hilos) > 1 else ""))
    if p := x["prediccion"]:
        out.append(f"  Memoria viva {p['con']['viva_mb']} MB. Predicción, guardada antes de probar: se frenaría con GOMEMLIMIT en {', '.join(str(k) for k, v in p['limites'].items() if v['se_frena']) or 'ninguno'}.")
    return "\n".join(out)


def resumen(raiz: Path, c: Freno, final: bool) -> str:
    baja = c.leer("baja")["baja"]
    bs = c.bloques([baja, "192", "384"] if baja else ["192", "384"])
    if len(bs) < BLOQUES and not final:
        return f"Hay {len(bs)} bloques completos de {BLOQUES}. No se muestra nada más hasta terminar. Si no se va a medir más: --resumen --final."
    x = r5.concluir(bs) | {"bloques": len(bs), "memoria_baja": baja, "prediccion": c.leer("corta")["prediccion"]}
    con, sin = [[raiz / f"{p}{i:{f}}{q}" for i in (1, 2, 3)] for p, f, q in (("bloque", "02", "-192"), ("sin-perf-r", "", ""))]
    limpias = lambda cs: [d for d in cs if (e := c.evaluada(d.name))["vale"] and not e["cuenta"]["freno"]]
    con, sin = limpias(con), limpias(sin)
    if min(len(con), len(sin)) < 2:
        x["altera"] = "no se pudo comprobar: quedaron menos de 2 corridas limpias de un lado"
    else:
        leer = lambda cs: [r5.leer_json(d / "resumen.json") for d in cs]
        v = velocidad.comparar(con, sin, "persistencia")
        nats = lambda rs: [r["contenedores"]["nats"]["cpu_nucleos"] for r in rs]
        if max(nats(leer(con)) + nats(leer(sin))) >= r4.CUOTA_LLENA * CPU_DE_NATS:
            v = {"se_puede": False, "motivo": "NATS llenó su cuota"}
        x["altera"] = {"p95": r4._dif([r4._p95(r) for r in leer(con)], [r4._p95(r) for r in leer(sin)]), "cpu_de_nats": r4._dif(nats(leer(con)), nats(leer(sin))) if v["se_puede"] else f"no se puede comparar: {v['motivo']}"}
    (raiz / "conclusion.json").write_text(json.dumps(x, ensure_ascii=False, indent=1), encoding="utf-8")
    return json.dumps(x, ensure_ascii=False, indent=1)


def main(argv: list[str] | None = None, raiz: Path = RESULTADOS) -> bool:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--corta", action="store_true")
    p.add_argument("--noche", type=int, choices=[1, 2])
    p.add_argument("--resumen", action="store_true")
    p.add_argument("--final", action="store_true")
    a = p.parse_args(argv)
    if a.resumen:
        print(resumen(raiz, Freno(raiz), a.final))
        return True
    if not a.corta and not a.noche:
        p.error("falta --corta, --noche o --resumen")
    if a.noche and not (raiz / "corta.json").exists():
        raise SystemExit("la prueba corta no pasó o no se corrió: la noche no se mide")
    if a.noche and (raiz / "conclusion.json").exists():
        raise SystemExit("ya se miró la comparación: no se mide más")
    preparar(raiz)
    if a.noche:
        Freno(raiz).noche(a.noche)
        return True
    x = corta(raiz, Freno(raiz))
    if x["pasa"]:
        (raiz / "codigo.json").write_text(json.dumps(cola.version_del_codigo(), indent=1), encoding="utf-8")
    print("\n" + resumen_corta(x), flush=True)
    return x["pasa"]


if __name__ == "__main__":
    main()
