"""Todas las mediciones de docs/v2/004 en una sola cola. Si se corta, el mismo comando sigue desde la última corrida terminada.

    python cola.py                     prueba corta, generador, primer límite, perfiles y corte
    python cola.py --sin corte         lo mismo, sin la pregunta 3
    python cola.py --correccion 1      antes y después de un cambio en el núcleo, cuando la cola ya terminó

Cada parte deja su conclusión en resultados-004/<parte>.json y no se vuelve a medir. Lo que pasa queda en resultados-004/bitacora.txt.
"""

from __future__ import annotations

import argparse
import itertools
import json
import subprocess
import sys
import traceback
from datetime import datetime
from pathlib import Path

import ensayo
import perfil
import reglas
import reglas_004 as r4
from serie import INTENTOS, Detener, Serie

RESULTADOS = ensayo.AQUI / "resultados-004"
CODIGO = ["cmd", "internal", "config", "deployments", "go.mod", "go.sum", "Dockerfile", "docker-compose.yml", "docker-compose.ensayo.yml", "docker-compose.reparto.yml"]
IMAGEN = "v2-capacidad-nucleo"
EN_USO = ["nucleo", "persistencia", "generador", "receptor"]


class Frenar(SystemExit):
    """Frena la cola entera, no solo una parte."""


class Tope(Exception):
    """La pregunta 1 llegó a sus 5 horas."""


def energia() -> str:
    """'Online' si la PC está enchufada, 'Offline' si está a batería y vacío si Windows no lo dice."""
    r = subprocess.run(["powershell.exe", "-NoProfile", "-Command", "Add-Type -AssemblyName System.Windows.Forms; [System.Windows.Forms.SystemInformation]::PowerStatus.PowerLineStatus"],
                       capture_output=True, text=True, timeout=60)
    return r.stdout.strip()


class Cola(Serie):
    """correr y comprobar hacen una corrida; se cambian por un sistema inventado en las pruebas."""

    def __init__(self, raiz: Path, correr=ensayo.correr, comprobar=ensayo.comprobar_generador, enchufada=energia, ajenos=ensayo.ajenos, analizar=perfil.analizar, fijar=lambda: None):
        super().__init__(raiz, correr)
        self.comprobar, self.enchufada, self.ajenos, self.analizar = comprobar, enchufada, ajenos, analizar
        self.fijar = fijar  # guarda qué versión del código se mide, cuando la prueba corta pasa
        self.usado = 0.0  # segundos de corridas, también las que no valieron

    def anotar(self, texto: str) -> None:
        linea = f"{datetime.now():%d/%m %H:%M:%S} {texto}"
        print(linea, flush=True)
        with (self.raiz / "bitacora.txt").open("a", encoding="utf-8") as f:
            f.write(linea + "\n")

    def condiciones(self) -> None:
        if self.ajenos():
            raise Frenar(f"hay otros contenedores en marcha: {', '.join(self.ajenos())}. No los detengo: la cola queda donde está.")
        if self.enchufada() != "Online":
            raise Frenar("la PC no está enchufada. La cola queda donde está.")

    def una(self, nombre: str, *args, hacer=None, revisar=None, **kw) -> dict:
        """Una corrida válida: la guardada o una nueva. Con INTENTOS que no valen, se detiene la parte.

        Un error del script cuenta solo en la ejecución en la que pasó: al repetir el comando se conserva y se informa, pero no impide medir.
        Una corrida cortada a la mitad no cuenta. revisar devuelve qué observaciones le faltan a la corrida, y se aplica también a las guardadas."""
        hacer, malas, motivo = hacer or self.correr, 0, ""
        for i in itertools.count(1):
            carpeta = self.raiz / f"{nombre}-i{i}"
            if (carpeta / "resumen.json").exists():
                r = self.validar(json.loads((carpeta / "resumen.json").read_text(encoding="utf-8")), carpeta, revisar)
            elif (carpeta / "error.txt").exists():
                self.anotar(f"{carpeta.name}: error de una ejecución anterior, no cuenta: {r4.ultima_linea(carpeta / 'error.txt')}")
                continue
            elif carpeta.exists():  # se cortó a la mitad: queda como está
                continue
            else:
                self.condiciones()
                try:
                    r = hacer(carpeta.name, *args, raiz=self.raiz, **kw)
                except Exception:
                    carpeta.mkdir(parents=True, exist_ok=True)
                    (carpeta / "error.txt").write_text(traceback.format_exc(), encoding="utf-8")
                    r = {"estado": "no vale", "motivos": [r4.ultima_linea(carpeta / "error.txt")]}
                    self.anotar(f"{carpeta.name}: error, {r['motivos'][0]}")
                else:
                    self.guardar_energia(carpeta)
                    r = self.validar(r, carpeta, revisar)
                    self.anotar(f"{carpeta.name}: {r.get('estado', 'terminó')} {'; '.join(r.get('motivos', []))}".rstrip())
            if r.get("terminado"):
                self.usado += (datetime.fromisoformat(r["terminado"]) - datetime.fromisoformat(r["comienzo"])).total_seconds()
            if r.get("estado") != "no vale":
                return r
            malas, motivo = malas + 1, "; ".join(r["motivos"])
            if malas == INTENTOS:
                raise Detener(f"{nombre} no valió: {motivo}")

    def guardar_energia(self, carpeta: Path) -> None:
        """Cómo terminó la corrida. Si la consulta falla, la corrida ya está hecha: queda como una observación que falta."""
        try:
            despues = self.enchufada() or None
        except Exception as e:
            self.anotar(f"{carpeta.name}: no se pudo consultar la energía: {e}")
            despues = None
        (carpeta / "energia.json").write_text(json.dumps({"antes": "Online", "despues": despues}), encoding="utf-8")

    @staticmethod
    def validar(r: dict, carpeta: Path, revisar=None) -> dict:
        r = r4.con_energia(r, carpeta)
        faltan = revisar(r) if revisar and r.get("estado") != "no vale" else []
        return r | {"estado": "no vale", "motivos": faltan + r["motivos"]} if faltan else r

    # --- El generador

    def generador(self) -> dict:
        intentos = []
        for carga in r4.CARGAS_DEL_GENERADOR:
            mal = {}
            for demora in r4.DEMORAS_MS:
                r = self.una(f"generador-{carga}-{demora}ms", carga, demora, hacer=self.comprobar)
                problemas = r4.problemas_del_generador(r, self.raiz / r["nombre"])
                if problemas:
                    mal[f"{demora} ms"] = problemas
            intentos.append({"carga": carga, "problemas": mal})
            if not mal:
                return self.guardar("generador", {"carga_maxima": int(carga / r4.MARGEN), "intentos": intentos})
        return self.guardar("generador", {"carga_maxima": None, "intentos": intentos})

    # --- Pregunta 1

    def medida(self, nombre: str, carga: int, segundos: int, cambios: dict[str, str]) -> dict:
        """Una corrida que cuenta. Si coincide con un pico de la notebook se repite, y con el tercero termina la búsqueda."""
        while True:
            self.n += 1
            if self.usado >= r4.TOPE_S:
                raise Tope
            r = self.una(f"{nombre}-r{self.n}", "capacidad", carga, segundos, cambios=cambios, paralelo=r4.LUGARES)
            c = r4.clase(r, self.pico(r))
            self.corridas.append({"nombre": r["nombre"], "carga": carga, "segundos": segundos, "cambios": cambios, "resultado": c, "motivos": r["motivos"]})
            if c == "pico":
                self.picos += 1
                if self.picos < r4.PICOS_MAXIMOS:
                    continue
            r["clase"] = "notebook" if c == "pico" else c
            return r

    def limite(self) -> dict:
        maxima = self.leer("generador")["carga_maxima"]
        if not maxima:
            raise Detener("la pregunta 1 no se hace: el generador no pasó la comprobación")
        self.usado, self.corridas = 0.0, []
        d = {"base": r4.BASE, "carga_maxima": maxima, "fallo": None, "confirmado": None, "inestables": [], "causa": None, "notebook": None, "llego_al_tope": False}
        try:
            self._buscar(d, [e for e in r4.ESCALONES if e <= maxima])
        except Tope:
            d["llego_al_tope"] = True
        return self.guardar("limite", d | {"horas": round(self.usado / 3600, 2), "corridas": self.corridas})

    def _buscar(self, d: dict, escalones: list[int]) -> None:
        validas: dict[int, list[dict]] = {}
        cuenta: dict[int, list[int]] = {}  # n y picos de cada escalón, para seguir donde quedó

        def medir(carga: int, segundos: int) -> str:
            self.n, self.picos = cuenta.get(carga, [0, 0])
            r = self.medida(f"limite-{carga}", carga, segundos, r4.BASE)
            cuenta[carga] = [self.n, self.picos]
            validas.setdefault(carga, []).append(r)
            return r["clase"]

        veces = lambda carga, c: sum(r["clase"] == c for r in validas[carga])

        def fallo(carga: int) -> None:
            n = veces(carga, "falla") + veces(carga, "sostiene")
            d["fallo"] = {"carga": carga, "fallas": veces(carga, "falla"), "corridas": n, "falta_la_tercera": n < 3}

        firmes = []
        for carga in escalones:
            c = medir(carga, 600)
            while c != "notebook" and veces(carga, "falla") and veces(carga, "falla") < 2 and veces(carga, "sostiene") < 2:
                c = medir(carga, 600)
            if c == "notebook":
                d["notebook"] = carga
                break
            if veces(carga, "falla") == 2:
                fallo(carga)  # antes de la tercera: si llega el tope, esto ya se sabe
                if len(validas[carga]) < 3 and medir(carga, 600) == "notebook":
                    d["notebook"] = carga
                fallo(carga)
                break
            if veces(carga, "falla"):
                d["inestables"].append(carga)
            else:
                firmes.append(carga)

        # El mayor que se sostuvo, completo a 3 corridas. Si no llega a 3 de 3, se baja uno.
        while firmes and d["confirmado"] is None:
            carga = firmes[-1]
            for segundos in (600, 900):
                if medir(carga, segundos) == "notebook":
                    break
            if veces(carga, "sostiene") == 3:
                d["confirmado"] = carga
                continue
            firmes.pop()
            if veces(carga, "notebook"):
                d["notebook"] = carga
            elif veces(carga, "falla") == 2:
                fallo(carga)
            else:
                d["inestables"].append(carga)

        if d["fallo"] and d["notebook"] is None:
            carga = d["fallo"]["carga"]
            menores = [e for e in escalones if e < carga and veces(e, "sostiene")]
            anterior = next(r for r in validas[menores[-1]] if r["clase"] == "sostiene") if menores else None
            self._causa(d, carga, [r for r in validas[carga] if r["clase"] == "falla"], anterior)

    def _causa(self, d: dict, carga: int, fallas: list[dict], anterior: dict | None) -> None:
        d["causa"] = {"probada": None, "intentos": []}
        for servicio, recurso in r4.sospechosos(fallas, anterior):
            x = {"servicio": servicio, "recurso": recurso}
            d["causa"]["intentos"].append(x)
            try:
                cambios = r4.duplicar(r4.BASE, servicio, recurso)
            except ValueError as e:
                x |= {"resultado": f"no se probó: {e}"}
                continue
            self.n = self.picos = 0
            x |= {"cambios": cambios, "resultado": "sin terminar"}
            clases = []
            for segundos in (600, 600, 900):
                clases.append(self.medida(f"causa-{servicio}-{recurso}-{carga}", carga, segundos, cambios)["clase"])
                if clases[-1] != "sostiene":
                    break
            x["resultado"] = "3 de 3 sostenidas" if clases == ["sostiene"] * 3 else f"no alcanza: la corrida {len(clases)} dio {clases[-1]}"
            if clases == ["sostiene"] * 3:
                d["causa"]["probada"] = [servicio, recurso]
                return
            if clases[-1] == "notebook":
                return

    # --- Pregunta 2

    def corrida_de_cpu(self, nombre: str, cuota: str, carga: int, con_perfil: bool, segundos: int = 180, desde: int = 60, perfil_s: int = 90, **kw) -> dict:
        def revisar(r: dict) -> list[str]:
            faltan = r4.faltan_para_la_cpu(r, con_perfil)
            if con_perfil and not faltan:
                try:
                    r["gasto"] = self.analizar(self.raiz / r["nombre"] / "nucleo.pb.gz")
                except Exception as e:
                    return [f"el perfil no se puede leer: {e}"]
            return faltan

        return self.una(nombre, "capacidad", carga, segundos, cambios={"NUCLEO_CPU": cuota}, paralelo=r4.LUGARES, descarte=desde, cpu_desde=desde,
                        perfil=perfil_s if con_perfil else 0, revisar=revisar, **kw)

    def cpu(self) -> dict:
        con, sin = {}, {}
        for n in (1, 2, 3):
            for cuota, carga in [*r4.COMO_LA_003[:3], *r4.CON_Y_SIN]:
                pares = [(con, True), (sin, False)] if (cuota, carga) in r4.CON_Y_SIN else [(con, True)]
                for donde, con_perfil in pares if n % 2 else pares[::-1]:  # se alterna cuál va primero
                    nombre = f"cpu-{cuota.replace('.', '')}-{carga}-{'con' if con_perfil else 'sin'}-r{n}"
                    donde.setdefault((cuota, carga), []).append(self.corrida_de_cpu(nombre, cuota, carga, con_perfil))
        return self.guardar("cpu", r4.concluir_perfil(con, sin))

    # --- Pregunta 3

    def corte(self) -> dict:
        corridas: dict[int, list[dict]] = {100: [], 20: []}
        for n in (1, 2, 3):
            for espera in (100, 20) if n % 2 else (20, 100):
                corridas[espera].append(self.una(f"corte-{espera}ms-r{n}", "corte", 60, 0, espera=espera, corte=(60, 600, 180)))
        return self.guardar("corte", r4.concluir_corte(corridas))

    # --- La corrección

    def correccion(self, n: int, antes: str, despues: str) -> dict:
        decide = self.leer("cpu")["carga_que_decide"]
        if not decide:
            raise Detener("no se corrige nada: con 1,00 de CPU el núcleo también llenó su cuota")
        donde = [("1.0", decide), ("0.5", 2400)]
        rs: dict[str, dict] = {antes: {c: [] for c in donde}, despues: {c: [] for c in donde}}
        for i in (1, 2, 3):
            for cuota, carga in donde:
                for imagen in (antes, despues) if i % 2 else (despues, antes):
                    nombre = f"correccion{n}-{cuota.replace('.', '')}-{carga}-{'antes' if imagen == antes else 'despues'}-r{i}"
                    rs[imagen][cuota, carga].append(self.corrida_de_cpu(nombre, cuota, carga, False, imagen=imagen))
        return self.guardar(f"correccion{n}", {"antes": antes, "despues": despues} | r4.concluir_correccion(rs[antes], rs[despues], decide))

    # --- La prueba corta

    def corta(self) -> dict:
        """Un ejemplar de cada tipo, con minutos de 10 s. No cuenta: muestra que todo se mide."""
        raiz = self.raiz / f"corta-{datetime.now():%Y%m%d-%H%M%S}"
        k = {"raiz": raiz, "minuto": 10, "paralelo": r4.LUGARES}
        self.condiciones()
        g = self.comprobar("generador", 6000, 30, segundos=20, **k)
        rs = [self.correr("limite", "capacidad", 2400, 40, cambios=r4.BASE, descarte=5, **k),
              self.correr("causa", "capacidad", 2400, 40, cambios=r4.duplicar(r4.BASE, "nats", "memoria"), descarte=5, **k),
              self.correr("cpu", "capacidad", 2400, 60, cambios={"NUCLEO_CPU": "1.0"}, descarte=20, cpu_desde=20, perfil=20, **k),
              self.correr("corte", "corte", 60, 0, espera=20, corte=(30, 40, 30), raiz=raiz, minuto=10, descarte=5)]
        mal = [] if g["generador"] else ["generador: no terminó"]
        mal += [f"{r['nombre']}: {'; '.join(r['motivos'])}" for r in rs if r["estado"] == "no vale"]
        reparto = self.analizar(raiz / "cpu" / "nucleo.pb.gz") if not mal else None
        if mal:
            raise Detener("; ".join(mal))
        self.fijar()
        return self.guardar("corta", {"carpeta": raiz.name, "estados": {r["nombre"]: [r["estado"], r["motivos"]] for r in rs},
                                      # Dura 20 s: el arranque son los primeros 5, como en las otras corridas cortas. Se informa y no frena.
                                      "generador": r4.problemas_del_generador(g, raiz / "generador", descarte=5), "grupos": reparto["grupos"], "cpu_por_fase": rs[-1]["cpu_por_fase"]})

    # --- Todo

    def todo(self, sin: list[str]) -> None:
        for parte in ("corta", "generador", "limite", "cpu", "corte"):
            if parte in sin:
                self.anotar(f"== {parte}: salteada")
                continue
            if (self.raiz / f"{parte}.json").exists():
                self.anotar(f"== {parte}: ya estaba")
                continue
            self.anotar(f"== {parte}: empieza")
            try:
                getattr(self, parte)()
                self.anotar(f"== {parte}: terminó")
            except (Detener, Exception) as e:  # Detener también es un SystemExit: va antes
                self.anotar(f"== {parte}: se detuvo. {e or type(e).__name__}")
                if not isinstance(e, Detener):
                    self.anotar(traceback.format_exc())
                if parte == "corta":  # si una corrida no se mide bien, no tiene sentido seguir
                    raise Frenar("la prueba corta no pasó") from e
            except SystemExit as e:  # Frenar, o ensayo.py si encontró otro contenedor
                self.anotar(f"== la cola se frenó: {e}")
                raise


def version_del_codigo() -> dict[str, str]:
    """El código que se mide, sin los scripts. Con cambios sin commit no se mide."""
    sucio = ensayo.git("status", "--porcelain", "--", *CODIGO)
    if sucio:
        raise Frenar(f"hay cambios sin commit en lo que se mide:\n{sucio}")
    return {x: ensayo.git("rev-parse", f"HEAD:{x}") for x in CODIGO}


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--sin", nargs="*", default=[], choices=["limite", "cpu", "corte"])
    ap.add_argument("--correccion", type=int, choices=[1, 2])
    a = ap.parse_args()
    sys.stdout.reconfigure(errors="replace")  # un símbolo raro en un error de Docker no tiene que frenar la cola
    RESULTADOS.mkdir(exist_ok=True)
    c = Cola(RESULTADOS)
    c.condiciones()
    version, archivo = version_del_codigo(), RESULTADOS / ("codigo.json" if not a.correccion else f"codigo-correccion{a.correccion}.json")
    if archivo.exists() and json.loads(archivo.read_text(encoding="utf-8")) != version:
        raise Frenar(f"el código cambió desde que empezó esta medición ({archivo.name}). No se mezclan corridas de dos versiones.")
    ensayo.construir(solo=EN_USO)
    if not a.correccion:
        ensayo.docker("tag", IMAGEN, f"{IMAGEN}:base")
        # Se fija cuando la prueba corta pasa: si no pasa, hay que poder corregir el código y volver a empezar.
        c.fijar = lambda: archivo.write_text(json.dumps(version, indent=1), encoding="utf-8")
        return c.todo(a.sin)
    despues = f"{IMAGEN}:cambio-{a.correccion}"
    ensayo.docker("tag", IMAGEN, despues)
    archivo.write_text(json.dumps(version, indent=1), encoding="utf-8")
    # El segundo cambio se compara con el primero solo si el primero se quedó.
    primera = a.correccion == 2 and c.leer("correccion1")["se_queda"]
    c.correccion(a.correccion, f"{IMAGEN}:cambio-1" if primera else f"{IMAGEN}:base", despues)


if __name__ == "__main__":
    main()
