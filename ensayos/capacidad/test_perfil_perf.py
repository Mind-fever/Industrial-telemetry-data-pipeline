"""El perfil del núcleo con perf, con un sistema inventado."""

import json

import pytest

import inventada as inv
import perf
import perfil_perf as pp
import perfil_tic
from test_cola import Falso

BIEN = {"cobertura_pct": 98.0, "sin_clasificar_pct": 1.0, "sin_nombre_pct": .5, "sin_pila_pct": .5, "pilas_cortadas_pct": 3.0, "sin_las_pilas_pct": 60.0, "muestras": 9000, "propias": {}}


def gasto(http=.45, nats=.25, **mas):
    g = {"http": http, "nats": nats, "sin_clasificar": .01}
    return BIEN | {"grupos": {n: {"parte": g.get(n, .05), "en_el_sistema": .1} for n in perf.GRUPOS}} | mas


def prog(perf_mal=(), pprof_mal=("trabajoB dio 16 % y es 9 %",), falso=False):
    return {"perf": {"cobertura_pct": 97., "partes_pct": {"a": 70}, "sin_clasificar_pct": .1, "mal": list(perf_mal)}, "pprof": {"cobertura_pct": 98., "partes_pct": {"a": 85}, "mal": list(pprof_mal)},
            "verdadero_pct": {"a": 70}, "cpu_nucleos": .25, "acepta_uno_falso": falso}


def test_evalua_las_dos_herramientas_con_la_misma_vara(tmp_path):
    def de(partes):
        return [perf.Muestra(100 + i * .02, 5_000_000, (f"main.trabajo{'A' if i % 100 < partes[0] else 'B' if i % 100 < partes[0] + partes[1] else 'C'}", "main.hacer", "runtime.goexit"), False) for i in range(3000)]
    x = {"desde_uptime": 100, "hasta_uptime": 160, "segundos": 60, "cpu_cgroup_ns": 15_000_000_000, "vueltas": [88, 8, 4], "cuota": .25, "perfil": "x", "por_segundo": 20}
    pprof = lambda c, n, y: perfil_tic.escribir(c, n, y, 14.8, {"trabajoA": .85, "trabajoB": .15, "trabajoC": 0})
    perf.guardar(de((88, 8)), tmp_path / "perf.json.gz")
    r = pp.evaluar_programa(tmp_path, x, pprof)
    assert r["perf"]["mal"] == [] and r["pprof"]["mal"] == ["trabajoB dio 15 % y es 8 %"] and not r["acepta_uno_falso"]
    perf.guardar(de((70, 20)), tmp_path / "perf.json.gz")
    assert len(pp.evaluar_programa(tmp_path, x, pprof)["perf"]["mal"]) == 3
    perf.guardar([m._replace(pila=m.pila[:1]) for m in de((88, 8))], tmp_path / "perf.json.gz")
    assert "sin nombre o sin pila" in pp.evaluar_programa(tmp_path, x, pprof)["perf"]["mal"][0]


@pytest.mark.parametrize("cambio,texto", [({}, None), ({"ratos-sin": prog(["registró 80 %"])}, "con perf, registró 80 %"), ({"fases-sin": prog(falso=True)}, "reparto falso"),
                                          ({"fases-0.25": prog(pprof_mal=()), "fases-0.5": prog(pprof_mal=())}, "el perfil de Go pasó"), ({"fases-0.25": prog(pprof_mal=())}, None)])
def test_controles_del_programa(cambio, texto):
    mal = pp.concluir_programa({n: prog() for n in ("fases-0.25", "fases-0.5", "fases-sin", "ratos-0.25", "ratos-sin")} | cambio)
    assert (not mal) if texto is None else texto in mal[0]


def cola(tmp_path, monkeypatch, da=lambda n: gasto(), resultados=None):
    monkeypatch.setattr(pp.velocidad, "comparar", lambda *a: {"se_puede": True})
    f = Falso(resultados=resultados)
    lados = {}
    def correr(n, *a, al_lado=None, **k):
        lados[n] = al_lado
        return f.correr(n, *a, **k)
    q = pp.Perf(tmp_path, correr=correr, enchufada=lambda: "Online", ajenos=lambda: [], analizar=lambda c: da(c.name))
    q.lados = lados
    return q


def correr_corta(tmp_path, monkeypatch, da=lambda n: gasto(), programa=None, **k):
    return pp.corta(tmp_path, lambda *a: {}, lambda c, x: programa or prog(), lambda raiz, analizar: cola(raiz, monkeypatch, da, **k))


def test_la_corta_entera(tmp_path, monkeypatch):
    x = correr_corta(tmp_path, monkeypatch)
    assert x["pasa"] and x["sin_conclusion"] == {} and len(x["programa"]) == 5 and len(x["nucleo"]) == 3 and x["altera"] == {"p95": 0, "cpu": 0}
    texto = pp.resumen_corta(x)
    assert "los controles pasaron" in texto and "no sirve" in texto and "Núcleo 600-con-1: perf registró 98,0 %" in texto
    assert correr_corta(tmp_path, None) == x  # no se repite


@pytest.mark.parametrize("da,detiene,sin", [
    (lambda n: gasto(sin_las_pilas_pct=2.0), "tiene que dar que no", 0),
    (lambda n: gasto(cobertura_pct=86.7), "en ninguna de las dos", 2),
    (lambda n: gasto(cobertura_pct=86.7 if "-600-" in n else 98), None, 1),
    (lambda n: gasto(sin_clasificar_pct=5.1 if "-2400-con-2" in n else 1), None, 1),
])
def test_la_corta_dice_que_no(tmp_path, monkeypatch, da, detiene, sin):
    x = correr_corta(tmp_path, monkeypatch, da)
    assert len(x["sin_conclusion"]) == sin and x["pasa"] == (detiene is None) and (not detiene or detiene in x["detiene"][0])
    assert (tmp_path / "corta.json").exists() == x["pasa"]


def test_si_el_programa_falla_no_se_toca_el_nucleo(tmp_path, monkeypatch):
    x = correr_corta(tmp_path, monkeypatch, programa=prog(["registró 80 %"]))
    assert not x["pasa"] and "nucleo" not in x
    def rompe(*_):
        raise ValueError("no se entiende esta línea")
    y = pp.corta(tmp_path / "b", rompe) if (tmp_path / "b").mkdir() is None else None
    assert not y["pasa"] and "no se entiende" in y["detiene"][0] and "NO PASÓ" in pp.resumen_corta(y)


def test_mide_primero_lo_que_importa_y_sin_perf_no_lleva_nada_al_lado(tmp_path, monkeypatch):
    q = cola(tmp_path, monkeypatch)
    x = q.medir([*pp.PRINCIPALES, *pp.SEGUNDA, *pp.RESTO], {})
    n = list(q.lados)
    assert len(n) == 27 and all(y.startswith("10-") for y in n[:12]) and all(y.startswith("05-2400") for y in n[12:18])
    assert all((lado is not None) == ("-con-" in y) for y, lado in q.lados.items())
    assert set(x["altera"]) == {"1.0 CPU, 2400 ev/s", "1.0 CPU, 600 ev/s", "0.5 CPU, 2400 ev/s"} and x["altera"]["0.5 CPU, 2400 ev/s"]["por_que_no_la_cpu"]
    assert all(r["gasta_mas"] == "http" for r in x["reparto"].values())
    (tmp_path / "nucleo.json").write_text(json.dumps(x), encoding="utf-8")
    assert "45,0 ±" in pp.resumen(tmp_path)


def test_una_combinacion_mala_no_detiene_a_las_demas(tmp_path, monkeypatch):
    q = cola(tmp_path, monkeypatch, lambda n: gasto(cobertura_pct=80) if n.startswith("10-2400-con-r2") else gasto(), resultados={"10-600-sin-r1-i1": "no vale", "10-600-sin-r1-i2": "no vale"})
    x = q.medir([*pp.PRINCIPALES, *pp.SEGUNDA], {})
    assert set(x["sin_conclusion"]) == {"1.0 CPU, 2400 ev/s", "1.0 CPU, 600 ev/s"} and list(x["reparto"]) == ["0.5 CPU, 2400 ev/s"]


def test_lo_que_no_se_sabe_puede_ser_del_segundo():
    assert pp.repartir([gasto(.40, .34)] * 3)["gasta_mas"] == "http"
    dudoso = gasto(.40, .34)
    dudoso["grupos"]["sin_clasificar"]["parte"] = .049
    assert pp.repartir([dudoso] * 3)["gasta_mas"] is None


def test_gasto_de_una_corrida_guardada(tmp_path):
    inv.escribir(tmp_path, segundos=60)
    perf.guardar([perf.Muestra(inv.ARRANCO + 2 + i * .0476, 5_000_000, inv.HTTP, False) for i in range(1150)], tmp_path / "perf.json.gz")
    g = pp.gasto(tmp_path)
    assert pp.por_que_no_sirve(g) is None and g["grupos"]["http"]["parte"] == 1 and g["sin_las_pilas_pct"] == 100
    assert "registró" in pp.por_que_no_sirve(g | {"cobertura_pct": 89.9}) and "sin nombre o sin pila" in pp.por_que_no_sirve(g | {"sin_clasificar_pct": 5.01})
