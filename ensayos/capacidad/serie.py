"""Encadena las corridas de docs/v2/003-capacidad-y-latencia y aplica sus reglas (reglas.py).

    python serie.py corta      prueba de cada tipo de corrida, unos 15 min; no cuenta (--solo TIPO para repetir algunos)
    python serie.py a1         límites de la tesis. Después se frena para mirar qué se agotó
    python serie.py a2         el límite agotado, duplicado
    python serie.py b1         latencia: candidatos, elección y confirmación
    python serie.py b2         con la espera elegida: escalón confirmado y corte de la base
    python serie.py a3         dos copias del núcleo

Agregado del 31/12/2026 (ver la spec):
    python serie.py a1-causa   repite el escalón que falló y busca uno que falle dos veces; a2 parte de ahí
    python serie.py b1-20ms    dos corridas más de 100 ms y de 20 ms, con los adaptadores

Cada tanda deja su conclusión en resultados/<tanda>.json. Si se corta, al repetir el comando sigue desde la última corrida
terminada. Una corrida que no vale se conserva y se repite una vez.
"""

from __future__ import annotations

import argparse
import csv
import json
import traceback
from datetime import datetime
from pathlib import Path

import ensayo
import reglas

INTENTOS = 2
REPETICIONES = [(2, 300), (3, 900)]  # la primera corrida, de 300 s, ya cuenta


class Detener(SystemExit):
    pass


class Serie:
    def __init__(self, raiz: Path, correr=ensayo.correr):
        self.raiz, self.correr = raiz, correr

    def una(self, nombre: str, *args, **kw) -> dict:
        """Una corrida válida: la que ya está guardada o una nueva."""
        validos = 0
        for i in range(1, 10):
            carpeta = self.raiz / f"{nombre}-i{i}"
            if (carpeta / "resumen.json").exists():
                r = json.loads((carpeta / "resumen.json").read_text(encoding="utf-8"))
            elif carpeta.exists():  # se cortó a la mitad: queda como está y no cuenta como intento
                continue
            else:
                r = self.correr(carpeta.name, *args, raiz=self.raiz, **kw)
            if r["estado"] != "no vale":
                return r
            validos += 1
            if validos == INTENTOS:
                raise Detener(f"{nombre} no valió {INTENTOS} veces: {'; '.join(r['motivos'])}. Hay que mirar por qué antes de seguir.")
        raise Detener(f"{nombre}: demasiadas corridas cortadas")

    def leer(self, tanda: str) -> dict:
        ruta = self.raiz / f"{tanda}.json"
        if not ruta.exists():
            raise Detener(f"falta la tanda {tanda}")
        return json.loads(ruta.read_text(encoding="utf-8"))

    def guardar(self, tanda: str, d: dict) -> dict:
        (self.raiz / f"{tanda}.json").write_text(json.dumps(d, ensure_ascii=False, indent=1), encoding="utf-8")
        print(json.dumps({"tanda": tanda} | d, ensure_ascii=False, indent=1))
        return d

    # --- Capacidad

    def pico(self, r: dict) -> bool:
        if not r.get("generador"):  # no terminó: no hay atraso que mirar
            return False
        carpeta = self.raiz / r["nombre"]
        lineas = [json.loads(x) for x in (carpeta / "generador.jsonl").read_text(encoding="utf-8").splitlines()]
        with (carpeta / "notebook.csv").open(encoding="utf-8") as f:
            cpu = [(float(x["segundo"]), float(x["cpu_total_pct"])) for x in csv.DictReader(f)]
        return reglas.coincide_con_pico(r, [(x["segundo"], x["atraso_max_ms"]) for x in lineas if "segundo" in x], cpu)

    def escalon(self, nombre: str, carga: int, segundos: int, **kw) -> dict:
        """Un escalón; si falla junto con un pico de la notebook, vale lo que dé la repetición."""
        r = self.una(nombre, "capacidad", carga, segundos, **kw)
        if r["estado"] == "falla" and self.pico(r):
            r = self.una(f"{nombre}-rep", "capacidad", carga, segundos, **kw)
        return r

    def confirmar(self, prefijo: str, sostenidos: list[int], fallo: dict | None, **kw) -> tuple[int | None, dict | None]:
        """Repite el mayor sostenido (5 y 15 min); si falla una, pasa al anterior."""
        sostenidos = list(sostenidos)
        while sostenidos:
            carga = sostenidos[-1]
            for n, segundos in REPETICIONES:
                r = self.escalon(f"{prefijo}-{carga}-r{n}", carga, segundos, **kw)
                if r["estado"] == "falla":
                    fallo = r
                    sostenidos.pop()
                    break
            else:
                return carga, fallo
        return None, fallo

    def subir(self, prefijo: str, escalones: list[int], **kw) -> tuple[list[int], dict | None]:
        sostenidos: list[int] = []
        for carga in escalones:
            r = self.escalon(f"{prefijo}-{carga}-r1", carga, 300, **kw)
            if r["estado"] == "falla":
                return sostenidos, r
            sostenidos.append(carga)
        return sostenidos, None

    def a1(self) -> dict:
        sostenidos, fallo = self.subir("a1", reglas.ESCALONES)
        confirmado, fallo = self.confirmar("a1", sostenidos, fallo)
        if confirmado is None:
            sostenidos, fallo_bajo = self.subir("a1", [reglas.ESCALON_BAJO])
            confirmado, fallo = self.confirmar("a1", sostenidos, fallo_bajo or fallo)
        return self.guardar("a1", {"confirmado": confirmado} | self.falla(fallo))

    def a1_causa(self) -> dict:
        """Desde el escalón que falló en a1, el primero que falla dos veces. El confirmado de a1 no cambia."""
        a1 = self.leer("a1")
        if not a1["fallo"]:
            raise Detener("en a1 no falló ningún escalón")
        for carga in [e for e in reglas.ESCALONES if e >= a1["fallo"]]:
            r = self.una(f"a1-{carga}-r1", "capacidad", carga, 300)
            if r["estado"] == "falla":
                rep = self.una(f"a1-{carga}-rep", "capacidad", carga, 300)
                if rep["estado"] == "falla":
                    limpias = [x for x in (rep, r) if not self.pico(x)]
                    d = self.falla((limpias or [rep])[0])
                    return self.guardar("a1-causa", {"confirmado": a1["confirmado"], "desde": carga} | d | {"duplicar": d["agotado"], "se_prueba_la_causa": bool(limpias)})
        # Ninguno falló dos veces: a2 duplica lo mismo, pero solo informa cuánto sostiene.
        return self.guardar("a1-causa", {"confirmado": a1["confirmado"], "desde": a1["fallo"]} | self.falla(None) | {"duplicar": a1["agotado"], "se_prueba_la_causa": False})

    @staticmethod
    def falla(r: dict | None) -> dict:
        if r is None:
            return {"fallo": None, "motivos": [], "notebook": [], "agotado": None}
        notebook = reglas.limite_de_notebook(r)
        # Si pudo ser la notebook, no se le atribuye al middleware.
        return {"fallo": r["carga"], "corrida": r["nombre"], "motivos": r["motivos"], "notebook": notebook,
                "agotado": None if notebook else reglas.recurso_agotado(r)}

    def a2(self) -> dict:
        causa = self.leer("a1-causa")
        if not causa["duplicar"]:
            raise Detener("el paso 2 no se hace: en a1 no se identificó un recurso agotado del middleware")
        cambios = reglas.duplicar(*causa["duplicar"])
        escalones = [e for e in [reglas.ESCALON_BAJO, *reglas.ESCALONES] if e >= causa["desde"]]
        sostenidos, fallo = self.subir("a2", escalones, cambios=cambios)
        confirmado, fallo = self.confirmar("a2", sostenidos, fallo, cambios=cambios)
        return self.guardar("a2", {"cambios": cambios, "confirmado": confirmado, "causa_probada": confirmado is not None and causa["se_prueba_la_causa"]} | self.falla(fallo))

    def a3(self, reparto: str) -> dict:
        causa, a2 = self.leer("a1-causa"), self.leer("a2")
        if tuple(causa["agotado"] or ()) != ("nucleo", "cpu") or not causa["se_prueba_la_causa"] or not a2["confirmado"]:
            raise Detener("el paso 3 no se hace: el límite no fue la CPU del núcleo, o el paso 2 no lo confirmó")
        escalones = [e for e in [reglas.ESCALON_BAJO, *reglas.ESCALONES] if e <= a2["confirmado"]]
        kw = {"copias": 2, "reparto": reparto}  # cada copia, con los límites de la tesis
        fallo = None
        while escalones:
            carga = escalones[-1]
            r = self.escalon(f"a3-{carga}-r1", carga, 300, **kw)
            if r["estado"] == "falla":
                fallo = r
            else:
                confirmado, fallo = self.confirmar("a3", [carga], fallo, **kw)
                if confirmado:
                    break
            escalones.pop()
        confirmado = escalones[-1] if escalones else None
        todos = [reglas.ESCALON_BAJO, *reglas.ESCALONES]
        reparte = confirmado is not None and todos.index(a2["confirmado"]) - todos.index(confirmado) <= 1
        return self.guardar("a3", {"reparto": reparto, "confirmado": confirmado, "una_copia": a2["confirmado"], "se_reparte": reparte} | self.falla(fallo))

    # --- Latencia

    def latencia(self, carga: str, espera: int, n: int) -> dict:
        return self.una(f"b1-{carga}-{espera}ms-r{n}", "latencia", "adaptadores" if carga == "adaptadores" else 600, 140, espera=espera)

    def b1(self) -> dict:
        corridas = {}
        for carga in ("adaptadores", "generador"):
            for espera in reglas.ESPERAS:
                corridas[carga, espera] = r = self.latencia(carga, espera, 1)
                if (carga, espera) == ("adaptadores", 100):
                    media, (desde, hasta) = r["latencia"]["todas"]["total"]["media"], reglas.CONTROL_MEDIA_MS
                    if not desde <= media <= hasta:
                        raise Detener(f"control: la media con 100 ms fue {media} ms y en A13 fue de 65 a 70. Hay que buscar la diferencia antes de seguir.")
        elegida, motivos = reglas.elegir(corridas)
        d = {"elegida": elegida, "descartadas": {e: m for e, m in motivos.items() if m}, "confirmada": None}
        if elegida != 100:
            fallas = []
            for carga in ("adaptadores", "generador"):
                for n in (2, 3):
                    for espera in (100, elegida):
                        r = self.latencia(carga, espera, n)
                        if espera == elegida and (r["estado"] == "falla" or not reglas.llega_al_objetivo(r)):
                            fallas.append(r["nombre"])
            d |= {"confirmada": not fallas, "no_llegaron": fallas}
        return self.guardar("b1", d | {"queda": elegida if d["confirmada"] else 100})

    def b1_20ms(self) -> dict:
        """Completa 3 corridas de 100 ms y 3 de 20 ms a 60 ev/s. No elige nada: queda la espera de b1."""
        rs = [self.latencia("adaptadores", espera, n) for n in (1, 2, 3) for espera in (100, 20)]
        return self.guardar("b1-20ms", {"queda": self.leer("b1")["queda"], "corridas": [
            {"nombre": r["nombre"], "estado": r["estado"], "cpu_total": r["cpu_total"], "media": r["latencia"]["todas"]["total"]["media"],
             "p95": r["latencia"]["todas"]["total"]["p95"]} for r in rs]})

    def b2(self) -> dict:
        a1, b1 = self.leer("a1"), self.leer("b1")
        if b1["queda"] == 100:
            raise Detener("b2 no hace falta: queda la espera de 100 ms")
        if not a1["confirmado"]:
            raise Detener("a1 no confirmó ningún escalón")
        escalon = self.una(f"b2-{a1['confirmado']}", "capacidad", a1["confirmado"], 300, espera=b1["queda"])
        corte = self.una("b2-corte", "corte", 60, 0, espera=b1["queda"], corte=(120, 600, 240))
        return self.guardar("b2", {"espera": b1["queda"], "escalon": a1["confirmado"], "sostiene_el_escalon": escalon["estado"] == "sostiene",
                                   "corte_sin_perdidas": corte["estado"] == "sostiene", "recuperacion_s": corte["recuperacion_s"],
                                   "motivos": escalon["motivos"] + corte["motivos"]})


def corta(raiz: Path, solo: list[str]) -> None:
    """Un ejemplar de cada tipo, con minutos de 10 s. Sirve para ver que todo se mide, no para concluir nada."""
    k = {"raiz": raiz, "minuto": 10, "descarte": 5}
    tipos = {
        # Con minutos de verdad, para ver si la frecuencia de la notebook es estable con carga.
        "capacidad-600": lambda n: ensayo.correr(n, "capacidad", 600, 240, raiz=raiz),
        "capacidad-2400": lambda n: ensayo.correr(n, "capacidad", 2400, 40, **k),
        "duplicado": lambda n: ensayo.correr(n, "capacidad", 600, 40, cambios=reglas.duplicar("nucleo", "cpu"), **k),
        "copias-dns": lambda n: ensayo.correr(n, "capacidad", 600, 40, copias=2, reparto="dns", **k),
        "copias-turnos": lambda n: ensayo.correr(n, "capacidad", 600, 40, copias=2, reparto="turnos", **k),
        "latencia-adaptadores": lambda n: ensayo.correr(n, "latencia", "adaptadores", 60, espera=20, **k),
        "latencia-generador": lambda n: ensayo.correr(n, "latencia", 600, 40, espera=20, **k),
        "corte": lambda n: ensayo.correr(n, "corte", 60, 0, espera=20, corte=(15, 30, 30), **k),
    }
    rotos = []
    for nombre in solo or tipos:
        try:
            r = tipos[nombre](nombre)
        except Exception:  # para ver los errores de todos los tipos en una sola pasada
            traceback.print_exc()
            rotos.append(nombre)
            continue
        lat = (r.get("latencia") or {}).get("todas") or next(iter((r.get("latencia") or {}).values()), {})
        print(f"    CPU {r['cpu_total']}; ms de media: " + " | ".join(f"{t} {x.get('media')}" for t, x in lat.items())
              + f"; disco {r.get('disco')}; copias {r.get('reparto_copias')}", flush=True)
    if rotos:
        raise SystemExit(f"con error: {', '.join(rotos)}")


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("tanda", choices=["corta", "a1", "a1-causa", "a2", "a3", "b1", "b1-20ms", "b2"])
    ap.add_argument("--reparto", choices=["dns", "turnos"], default="dns", help="a3: lo que haya mostrado la prueba corta")
    ap.add_argument("--solo", nargs="*", default=[], help="corta: solo estos tipos")
    a = ap.parse_args()
    if (ensayo.RESULTADOS / f"{a.tanda}.json").exists():
        raise SystemExit(f"{a.tanda} ya terminó: su conclusión está en resultados/{a.tanda}.json y no se pisa.")
    if ensayo.ajenos():
        raise SystemExit(f"hay otros contenedores en marcha: {', '.join(ensayo.ajenos())}. Detenelos antes de medir.")
    ensayo.construir()
    if a.tanda == "corta":
        return corta(ensayo.RESULTADOS / f"corta-{datetime.now():%Y%m%d-%H%M%S}", a.solo)
    ensayo.RESULTADOS.mkdir(exist_ok=True)
    s = Serie(ensayo.RESULTADOS)
    s.a3(a.reparto) if a.tanda == "a3" else getattr(s, a.tanda.replace("-", "_"))()


if __name__ == "__main__":
    main()
