"""La 005 con corridas inventadas: qué es un freno, de quién es la culpa, los controles y la noche."""

import json
import shutil
from datetime import datetime

import pytest

import freno
import inventada as inv
import reglas_005 as r5
from serie import Detener

FRENO = (330, 342)


def evaluar(c, **k):
    inv.escribir(c, **k)
    return r5.evaluar(c)


def test_el_recolector_con_el_limite_actuando(tmp_path):
    x = evaluar(tmp_path / "a", freno=FRENO)
    assert x["vale"], x["motivos"]
    f, = x["frenos"]
    assert f["dictamen"] == "recolector" and f["sin_salir_s"] > 10 and not f["pico"] and f["recolector"]["total"] == pytest.approx(70, abs=2)
    assert f["recolector_sano"] == pytest.approx(10, abs=1) and f["ciclo"]["empezo"] == 330 and f["ciclo"]["lentos_antes"] == [4, 5, 6]


@pytest.mark.parametrize("cambio,dictamen", [
    ({"gc_freno": .1}, "no fue el recolector"),
    ({"actua": lambda s: False}, "no fue el recolector"),
    ({"gc_freno": .33}, "no se sabe: el recolector gastó algo intermedio"),
    ({"ocioso": .9}, "recolector, sobre todo el ocioso"),
    ({"testigo": lambda s: 1500 if 325 <= s < 345 else 1000}, "pudo ser la máquina"),
    ({"testigo": lambda s: 1200 if 325 <= s < 345 else 1000}, "recolector"),
    ({"testigo": lambda s: 1500 if 325 <= s < 345 or s % 60 > 40 else 1000}, "recolector"),     # así de lenta anda siempre, y no se frena
    ({"cobertura": .7}, "no se sabe: perf no lo cubrió bien"),
    ({"rss": lambda s: 100}, "no se sabe: faltan tramos sanos con la memoria alta"),
])
def test_de_quien_es_la_culpa(tmp_path, cambio, dictamen):
    f, = evaluar(tmp_path / "a", freno=FRENO, **cambio)["frenos"]
    assert f["dictamen"] == dictamen


def test_cuota_llena_sin_efecto_no_es_un_freno(tmp_path):
    x = evaluar(tmp_path / "a", lleno=True, usa=.5)
    assert not x["frenos"] and x["cuenta"]["cuota llena sin efecto"] > 100 and x["vale"]


@pytest.mark.parametrize("cambio,motivo", [({"cobertura": .8}, "perf registró"), ({"estado": "no vale", "motivos": ["se cortó"]}, "se cortó")])
def test_cuando_no_vale(tmp_path, cambio, motivo):
    x = evaluar(tmp_path / "a", **cambio)
    assert not x["vale"] and motivo in " ".join(x["motivos"])


def test_sin_perf_tambien_ve_el_freno_y_el_testigo(tmp_path):
    x = evaluar(tmp_path / "a", freno=FRENO, con=False)
    assert x["vale"] and x["cuenta"]["freno"] and not x["frenos"]
    (tmp_path / "a" / "testigo.jsonl").write_text("", encoding="utf-8")
    assert "testigo" in r5.evaluar(tmp_path / "a")["motivos"][0]


@pytest.mark.parametrize("como", [{}, {"generador": None, "generador_termino": False}])
def test_el_peor_freno_tambien_cuenta(tmp_path, como):
    x = evaluar(tmp_path / "a", freno=(330, 600), corta_en=365, estado="falla", **como)
    assert x["vale"], x["motivos"]
    f, = x["frenos"]
    assert f["dictamen"] == "recolector" and f["al"] > 580 and f["sin_salir_s"] > 200
    (tmp_path / "a" / "generador.jsonl").write_text("", encoding="utf-8")
    assert not r5.evaluar(tmp_path / "a")["vale"]


def test_si_el_que_se_atraso_es_el_generador_falta_un_dato(tmp_path):
    x = evaluar(tmp_path / "a", corta_en=365, generador={"enviados": 1, "previstos": 2, "causa_del_atraso": "generador"})
    assert "el envío por segundo está incompleto" in x["motivos"]


def test_un_freno_sin_perf_no_pasa_por_una_corrida_sin_frenos(tmp_path):
    inv.escribir(tmp_path / "a", freno=FRENO, estado="falla", con=False, al_lado=None, sin_observacion=["lo que acompaña a la corrida: perf no terminó"])
    x = r5.evaluar(tmp_path / "a")
    assert not x["vale"] and "perf no terminó" in x["motivos"][0]


def test_testigo_solo():
    l = lambda carga, n=46, gasta=5_000_000: [{"uptime": 102.0 + i, "us": [carga if i > 25 else 1000] * 5, "cpu_ns": i * gasta} for i in range(n)]
    assert freno.ver_testigo(l(1600), 26)["mal"] == []
    assert "no ve la máquina" in freno.ver_testigo(l(1200), 26)["mal"][0] and "líneas" in freno.ver_testigo(l(1600, 5), 26)["mal"][0]
    assert "gastó" in freno.ver_testigo(l(1600, gasta=50_000_000), 26)["mal"][0]


def test_registro_incompleto_o_sin_entender():
    assert not r5.registro_completo([]) and not r5.registro_completo([{"n": 1}, {"n": 50}]) and not r5.registro_completo([{"n": 9}, {"n": 10}])
    assert r5.leer_registro("cualquier cosa", 0) == []


def test_fisher_y_las_conclusiones():
    assert r5.fisher(5, 22, 0, 22) == pytest.approx(.0242, abs=.001) and r5.fisher(0, 5, 0, 5) == 1
    x = lambda d=None, pico=False: {"estado": "sostiene", "frenos": [{"dictamen": d, "pico": pico}] if d else []}
    def b(n192, n384=0, nbaja=0, d="recolector", pico=False):
        return [{"baja": x("recolector" if i < nbaja else None), "192": x(d if i < n192 else None, pico), "384": x("recolector" if i < n384 else None)} for i in range(22)]
    c = lambda *a, **k: r5.concluir(b(*a, **k))["conclusion"]
    assert c(6) == "Confirmada." and c(1, d="no fue el recolector").startswith("Descartada") and c(3, 5).startswith("No se sostiene")
    assert c(1, 0, 15).startswith("Muy apoyada") and c(0, 0, 15).startswith("La falta de memoria puede") and c(1) == "No se concluye."
    assert "pudo ser la máquina" and c(6, d="pudo ser la máquina") == "No se concluye."
    assert c(6, pico=True).startswith("No se concluye: depende de frenos")
    assert "menos de 11" in r5.concluir(b(6)[:10])["conclusion"]
    sin_baja = [{m: y for m, y in z.items() if m != "baja" or i < 2} for i, z in enumerate(b(6))]
    assert r5.concluir(sin_baja)["conclusion"] == "Confirmada." and r5.concluir(sin_baja)["cuenta"]["baja"]["corridas"] == 2


def test_la_prediccion_baja_con_menos_lugar():
    p = r5.predecir({"viva_mb": 60, "fuera_mb": 20, "pide_mb_s": 60, "cpu_por_pasada_s": .03})
    assert [v["cpu_del_recolector"] for v in p.values()] == sorted(v["cpu_del_recolector"] for v in p.values())
    assert r5.predecir({"viva_mb": 100, "fuera_mb": 20, "pide_mb_s": 60, "cpu_por_pasada_s": .03})[115] == {"lugar_mb": -5, "cpu_del_recolector": None, "se_frena": True}


# --- El orden de todo, con un sistema inventado

class Sistema:
    """Escribe corridas inventadas. que: nombre -> cambios; un error se lanza."""

    def __init__(self, que=lambda n: {}):
        self.que, self.hechas, self.iguales = que, [], {}

    def correr(self, nombre, *_, al_lado, raiz, cambios, evento_de_mas=False, **k):
        self.hechas.append((nombre, al_lado.keywords, cambios))
        x = dict(self.que(nombre))
        if "error" in x:
            if x.get("empezo"):
                al_lado.empezo.append(1)
            raise RuntimeError(x["error"])
        segundos = _[2]
        if evento_de_mas:
            x = {"control_evento_de_mas": {"faltan": 1, "sobran": 0, "valor_distinto": 0}} | x
        todo = dict(segundos=segundos, limite=int(cambios["NATS_GOMEMLIMIT"].removesuffix("MiB")), con=bool(al_lado.keywords["mirar"]), **x)
        # Inventar una tarda un segundo: las iguales se copian.
        if (clave := str(todo)) in self.iguales:
            shutil.copytree(self.iguales[clave], raiz / nombre)
        else:
            inv.escribir(raiz / nombre, **todo)
            self.iguales[clave] = raiz / nombre


def de_la_corta(n):
    if n.endswith("freno-cpu"):
        return {"freno": (330, 342), "gc_freno": .1}
    if n.endswith("cuota-llena"):
        return {"lleno": True, "usa": .5, "testigo": lambda s: 1800 if 170 <= s < 190 else 1000}
    if n.endswith("memoria-viva"):
        return {"actua": lambda s: False}
    return {"gc": .8, "actua": lambda s: True} if n.endswith("recolector") else {}


def armar(raiz, que=lambda n: {}):
    s = Sistema(que)
    return freno.Freno(raiz, correr=s.correr, enchufada=lambda: "Online", ajenos=lambda: []), s


VE = lambda carpeta: {"mal": []}


def test_la_corta_entera(tmp_path):
    c, s = armar(tmp_path, de_la_corta)
    x = freno.corta(tmp_path, c, VE)
    assert x["pasa"], {k: v["mal"] for k, v in x["controles"].items()}
    assert len(s.hechas) == 4 and set(x["prediccion"]["limites"]) == set(r5.GOMEMLIMITS) and x["controles"]["recolector provocado"]["gomemlimit"] == 30
    t = freno.resumen_corta(x)
    assert "los controles pasaron" in t and "NATS no se frenó" in t and "Hilos de Go" in t


@pytest.mark.parametrize("cual,cambio,texto", [
    ("freno-cpu", {"gc_freno": .8}, "del freno provocado por CPU dijo: recolector"),
    ("freno-cpu", {"freno": None}, "no se vio el freno"),
    ("freno-cpu", {"control_evento_de_mas": {"faltan": 0, "sobran": 0, "valor_distinto": 0}}, "nunca se envió"),
    ("cuota-llena", {"testigo": lambda s: 1000}, "no vio la máquina lenta"),
    ("cuota-llena", {"gc": .5}, "no separa"),
    ("cuota-llena", {"lleno": False}, "no llenó su cuota"),
    ("memoria-viva", {"actua": lambda s: True}, "el límite actuó"),
    ("recolector", {"gc": .2}, "tenía que ser 40"),
    ("recolector", {"error": "NATS no arrancó"}, "NATS no arrancó"),
])
def test_un_control_mal_no_deja_medir_y_los_demas_corren(tmp_path, cual, cambio, texto):
    c, s = armar(tmp_path, lambda n: de_la_corta(n) | (cambio if n.endswith(cual) else {}))
    x = freno.corta(tmp_path, c, VE)
    assert not x["pasa"] and len(s.hechas) == (5 if "error" in cambio else 4) and not (tmp_path / "corta.json").exists()
    assert texto in " ".join(m for v in x["controles"].values() for m in v["mal"]) and "NO PASÓ" in freno.resumen_corta(x)


def test_si_el_testigo_no_sirve_no_se_gasta_lo_demas(tmp_path):
    c, s = armar(tmp_path, de_la_corta)
    x = freno.corta(tmp_path, c, lambda carpeta: {"mal": ["no ve la máquina cargada"]})
    assert not x["pasa"] and not s.hechas and "no ve la máquina cargada" in freno.resumen_corta(x)


def de_noche(raiz, baja, que=lambda n: {}):
    (raiz / "corta.json").write_text('{"prediccion": null}', encoding="utf-8")
    (raiz / "baja.json").write_text(json.dumps({"baja": baja}), encoding="utf-8")
    return armar(raiz, que)


def test_algo_roto_detiene_la_noche_y_se_puede_seguir(tmp_path):
    roto = [True]
    c, s = de_noche(tmp_path, None, lambda n: {"error": "disco lleno"} if roto[0] else {"estado": "no vale", "motivos": ["x"]})
    with pytest.raises(Detener, match="dos errores seguidos"):
        c.noche(1, ahora=lambda: datetime(2027, 1, 1, 22))
    assert len(s.hechas) == 2
    roto[0] = False
    armar(tmp_path)
    c2 = freno.Freno(tmp_path, correr=s.correr, enchufada=lambda: "Online", ajenos=lambda: [])
    c2.noche(1, ahora=lambda: datetime(2027, 1, 1, 22))
    assert len(s.hechas) == 2 + 22 + 3      # ninguna se perdió


def test_abandonar_la_baja_no_tira_las_otras_dos(tmp_path, monkeypatch):
    c, _ = de_noche(tmp_path, "129")
    for b in range(1, 4):
        for m in ("192", "384", *(["129"] if b < 3 else [])):
            (tmp_path / f"bloque{b:02}-{m}").mkdir()
    monkeypatch.setattr(c, "evaluada", lambda n: {"vale": (tmp_path / n).exists() and n != "bloque02-129"})
    monkeypatch.setattr(c, "muertes", lambda m: 2)
    assert [sorted(x) for x in c.bloques(["129", "192", "384"])] == [["192", "384", "baja"], ["192", "384"], ["192", "384"]]
    monkeypatch.setattr(c, "muertes", lambda m: 1)
    assert len(c.bloques(["129", "192", "384"])) == 1


def test_elegir_repite_la_que_no_vale(tmp_path):
    (tmp_path / "corta.json").write_text('{"prediccion": null}', encoding="utf-8")
    c, s = armar(tmp_path, lambda n: {"estado": "no vale", "motivos": ["x"]} if n == "elige-144" else {"freno": FRENO} if n == "elige-144-2" else {})
    assert c.elegir(lambda m: True) == "144" and [h[0] for h in s.hechas] == ["elige-144", "elige-144-2"]


def test_la_noche_no_cuenta_lo_que_ve(tmp_path, capsys):
    (tmp_path / "corta.json").write_text('{"prediccion": null}', encoding="utf-8")
    c, s = armar(tmp_path, lambda n: {"freno": FRENO} if n in ("elige-129", "bloque02-192") else {"error": "se cayó", "empezo": True} if n == "bloque03-384" else {})
    c.noche(1, ahora=lambda: datetime(2027, 1, 1, 22))
    n = [h[0] for h in s.hechas]
    assert n[:2] == ["elige-144", "elige-129"] and len(n) == 2 + 33 + 3 and len(set(n)) == len(n)
    assert n.index("sin-perf-r1") > n.index("bloque01-192") and n.index("sin-perf-r2") < n.index("bloque02-192")
    assert not any(h[1]["mirar"] or "NATS_GODEBUG" in h[2] for h in s.hechas if h[0].startswith("sin-perf"))
    salida = capsys.readouterr().out
    assert "bloques completos: 10 de 22" in salida and "freno" not in salida.replace("se frenó", "") and "recolector" not in salida
    c.noche(1, ahora=lambda: datetime(2027, 1, 1, 23))
    assert len(s.hechas) == len(n)          # ni la que se cayó se repite


def test_no_empieza_lo_que_no_termina_antes_del_4(tmp_path):
    (tmp_path / "corta.json").write_text('{"prediccion": null}', encoding="utf-8")
    (tmp_path / "baja.json").write_text('{"baja": "129"}', encoding="utf-8")
    c, s = armar(tmp_path)
    c.noche(1, ahora=lambda: datetime(2027, 1, 3, 23, 20))
    assert s.hechas == []


def test_la_segunda_noche_necesita_sus_controles(tmp_path):
    (tmp_path / "corta.json").write_text('{"prediccion": null}', encoding="utf-8")
    c, s = armar(tmp_path)
    with pytest.raises(Detener, match="segunda noche"):
        c.noche(2, ahora=lambda: datetime(2027, 1, 2, 22))
    assert len(s.hechas) == 2               # valieron y dieron mal: no se repiten


def test_el_resumen_no_muestra_nada_antes_de_tiempo(tmp_path):
    (tmp_path / "corta.json").write_text('{"prediccion": null}', encoding="utf-8")
    (tmp_path / "baja.json").write_text('{"baja": null}', encoding="utf-8")
    c, _ = armar(tmp_path)
    assert "No se muestra nada" in freno.resumen(tmp_path, c, False)
    x = json.loads(freno.resumen(tmp_path, c, True))
    assert "menos de 11" in x["conclusion"] and "no se pudo comprobar" in x["altera"]
