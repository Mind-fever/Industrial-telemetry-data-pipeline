"""La cola de docs/v2/004 contra un sistema inventado. Sin Docker."""

import json
import time
from datetime import datetime, timedelta

import pytest

import cola
import ensayo
import perfil
import reglas
import reglas_004 as r4
from cola import Cola, Frenar
from serie import Detener
from test_reglas import corrida

GRUPOS = {"recolector": 0.05, "planificador": 0.4, "http": 0.3, "json_y_transformacion": 0.05, "nats": 0.15, "metricas_y_log": 0.0, "otros": 0.05}


def por_segundo(carpeta, segundos, atrasos):
    """El registro del generador: 5 ms en cada segundo, salvo los de atrasos. Con None, ese segundo falta."""
    ms = {s: 5 for s in range(segundos)} | atrasos
    lineas = [{"segundos": segundos}, *({"segundo": s, "atraso_max_ms": x} for s, x in ms.items() if x is not None), {"enviados": 9}]
    (carpeta / "generador.jsonl").write_text("\n".join(map(json.dumps, lineas)), encoding="utf-8")


class Falso:
    """tope: hasta qué carga sostiene con los límites de base, y cuál es el recurso que la frena.

    resultados cambia corridas sueltas: 'falla', 'sostiene', 'pico', 'notebook', 'no vale', 'error' o 'corte de luz'."""

    def __init__(self, tope=9999, frena=("nats", "memoria"), resultados=None, demanda=lambda carga: 0.22 + carga / 6000, generador=9999, corte=None, imagenes=None):
        self.tope, self.frena, self.resultados, self.demanda, self.max_generador = tope, frena, resultados or {}, demanda, generador
        self.nombres, self.corte, self.imagenes = [], corte or {}, imagenes or {}

    def correr(self, nombre, tipo, carga, segundos, espera=100, cambios=None, raiz=None, corte=None, perfil=0, imagen="", **kw):
        self.nombres.append(nombre)
        (raiz / nombre).mkdir(parents=True)
        que = self.resultados.get(nombre)
        if que == "corte de luz":
            raise KeyboardInterrupt
        if que == "error":
            raise RuntimeError("compose up: algo salió mal")
        limites = r4.limites(cambios or {})
        servicio, recurso = self.frena
        i = 0 if recurso == "cpu" else 1
        tope = self.tope * limites[servicio][i] / r4.limites(r4.BASE)[servicio][i]
        falla = que in ("falla", "pico", "notebook") or que is None and tipo == "capacidad" and carga > tope
        segundos = sum(corte) if corte else segundos
        usa = min(self.demanda(carga) * self.imagenes.get(imagen, 1), 0.99 * limites["nucleo"][0])
        ms = 40 if falla else 5
        inicio = datetime(2027, 1, 1)
        r = corrida(carga=carga, nombre=nombre, tipo=tipo, espera_ms=espera, reparto="dns", perfil_s=perfil, segundos=segundos, cambios=cambios or {}, recuperacion_s=4.0, reentregas=0, corte_s=600.0, cola_al_volver=36000,
                    comienzo=inicio.isoformat(), terminado=(inicio + timedelta(seconds=segundos + 60)).isoformat(),
                    latencia={"carga-01": {"total": {"p95": 110 + ms}, "lectura_a_cola": {"media": ms}, "cola_a_cierre": {"media": 50}, "cierre_a_204": {"media": 5}}},
                    cpu_por_fase={f: {"total": 0.1 + (0.04 if espera == 20 else 0)} for f in ("antes", "durante", "despues")})
        for n, c in r["contenedores"].items():
            c |= {"limite_cpu": limites[n][0], "limite_mib": limites[n][1], "cpu_nucleos": 0.3 * limites[n][0], "rss_max_mib": 0.3 * limites[n][1]}
        r["contenedores"]["nucleo"]["cpu_nucleos"] = usa
        if falla:
            r["generador"] |= {"atraso_max_ms": 5000, "causa_del_atraso": "sistema"}
            r["contenedores"][servicio]["rss_max_mib" if i else "cpu_nucleos"] = 0.99 * limites[servicio][i]
        if que == "notebook":
            r["notebook"]["cpu_por_minuto"] = [90, 91]
        if que == "no vale":
            r["sin_observacion"] = ["cola"]
        if perfil:
            r["perfil"] = {"desde_s": 60, "hasta_s": 150, "nucleo_durante": usa, "nucleo_fuera": usa}
        r |= self.corte.get(nombre, {})
        r["estado"], r["motivos"] = reglas.estado(r)
        (raiz / nombre / "generador.jsonl").write_text(json.dumps({"segundo": 30, "atraso_max_ms": 5000 if falla else 5}), encoding="utf-8")
        (raiz / nombre / "notebook.csv").write_text(f"segundo,cpu_total_pct\n29.0,{99 if que == 'pico' else 40}\n", encoding="utf-8")
        (raiz / nombre / "nucleo.pb.gz").write_text(json.dumps({"cpu": usa}), encoding="utf-8")
        (raiz / nombre / "resumen.json").write_text(json.dumps(r), encoding="utf-8")
        return r

    def comprobar(self, nombre, carga, demora, segundos=120, raiz=None, **kw):
        self.nombres.append(nombre)
        (raiz / nombre).mkdir(parents=True)
        r = {"nombre": nombre, "generador_termino": True, "notebook": {"cpu_por_minuto": [30, 30]},
             "generador": {"reintentos": 0, "rechazadas": 0, "enviados": 9, "previstos": 9}}
        r["segundos"] = segundos
        por_segundo(raiz / nombre, segundos, {} if carga <= self.max_generador else {segundos - 1: 700})
        (raiz / nombre / "resumen.json").write_text(json.dumps(r), encoding="utf-8")
        return r

    def analizar(self, archivo):
        cpu = json.loads(archivo.read_text(encoding="utf-8"))["cpu"]
        return {"cpu_nucleos": 0.97 * cpu, "grupos": {g: {"parte": p, "nucleos": p * cpu} for g, p in GRUPOS.items()}, "propias": {"main.(*servidor).recibir": 0.2, "main.decodificar": 0.04}}


def armar(raiz, enchufada="Online", ajenos=(), **kw) -> tuple[Cola, Falso]:
    f = Falso(**kw)
    return Cola(raiz, f.correr, f.comprobar, lambda: enchufada, lambda: list(ajenos), f.analizar), f


def limite(raiz, **kw) -> tuple[dict, list[str]]:
    c, f = armar(raiz, **kw)
    c.guardar("generador", {"carga_maxima": 4800})
    return c.limite(), f.nombres


# --- El generador

def test_generador(tmp_path):
    c, f = armar(tmp_path)
    assert c.generador()["carga_maxima"] == 4800 and f.nombres == ["generador-6000-0ms-i1", "generador-6000-30ms-i1"]


def test_si_el_generador_no_puede_se_baja_la_carga(tmp_path):
    c, f = armar(tmp_path / "a", generador=5000) if (tmp_path / "a").mkdir() is None else None
    assert c.generador()["carga_maxima"] == 3840 and len(f.nombres) == 4
    c.limite()
    assert not [n for n in f.nombres if n.startswith("limite-4")]
    (tmp_path / "b").mkdir()
    c, _ = armar(tmp_path / "b", generador=1000)
    assert c.generador()["carga_maxima"] is None
    with pytest.raises(Detener, match="no se hace"):
        c.limite()


@pytest.mark.parametrize("cambio", [{"generador": None}, {"generador_termino": False}, {"generador": {"rechazadas": 1}}, {"generador": {"reintentos": 1}},
                                    {"generador": {"enviados": 8}}, {"notebook": {"cpu_por_minuto": [40, 51]}}, {"notebook": {"cpu_por_minuto": [40, None]}}])
def test_problemas_del_generador(tmp_path, cambio):
    r = comprobacion()
    por_segundo(tmp_path, 120, {})
    assert r4.problemas_del_generador(r, tmp_path) == []
    for k, v in cambio.items():
        r[k] = {**r[k], **v} if isinstance(v, dict) else v
    assert len(r4.problemas_del_generador(r, tmp_path)) == 1


def comprobacion(segundos=120) -> dict:
    return {"segundos": segundos, "generador_termino": True, "notebook": {"cpu_por_minuto": [40, 50]}, "generador": {"reintentos": 0, "rechazadas": 0, "enviados": 9, "previstos": 9}}


@pytest.mark.parametrize("atrasos,problema", [
    ({0: 163}, None), ({19: 1000}, None), ({20: 100}, None),  # los bordes de la regla
    ({20: 163}, "163 ms desde el segundo 20"), ({119: 101}, "101 ms desde"), ({120: 163}, "163 ms desde"),  # el 120 es el resto del último envío
    ({0: 1001}, "1001 ms antes del segundo 20"), ({19: 1001}, "1001 ms antes del"),
    ({0: None}, "incompleto"), ({57: None}, "incompleto"), ({119: None}, "incompleto")])
def test_el_atraso_del_generador_segun_el_segundo(tmp_path, atrasos, problema):
    por_segundo(tmp_path, 120, atrasos)
    p = r4.problemas_del_generador(comprobacion(), tmp_path)
    assert p == [] if problema is None else len(p) == 1 and problema in p[0]


def test_sin_registro_por_segundo_o_cortado_no_pasa(tmp_path):
    assert r4.problemas_del_generador(comprobacion(), tmp_path) == ["el registro por segundo está incompleto"]
    por_segundo(tmp_path, 120, {})
    entero = (tmp_path / "generador.jsonl").read_text(encoding="utf-8")
    (tmp_path / "generador.jsonl").write_text(entero[:len(entero) // 2], encoding="utf-8")
    assert r4.problemas_del_generador(comprobacion(), tmp_path) == ["el registro por segundo está incompleto"]


def test_en_la_prueba_corta_el_arranque_son_5_segundos(tmp_path):
    for segundo, pasa in ((4, True), (5, False)):
        por_segundo(tmp_path, 20, {segundo: 163})
        assert (r4.problemas_del_generador(comprobacion(20), tmp_path, descarte=5) == []) is pasa


def test_las_corridas_de_la_regla_anterior_no_se_usan(tmp_path):
    """Como queda la carpeta de verdad: la prueba corta hecha y la comprobación vieja aparte."""
    (tmp_path / r4.REGLA_ANTERIOR).mkdir()
    armar(tmp_path / r4.REGLA_ANTERIOR, generador=4000)[0].generador()
    c, f = armar(tmp_path)
    c.guardar("corta", {})
    c.todo(["limite", "cpu", "corte"])
    assert f.nombres == ["generador-6000-0ms-i1", "generador-6000-30ms-i1"] and c.leer("generador")["carga_maxima"] == 4800


# --- Pregunta 1

def test_dos_fallas_y_la_causa_probada(tmp_path):
    r, nombres = limite(tmp_path, tope=3000)
    assert nombres == ["limite-2400-r1-i1", "limite-2800-r1-i1", "limite-3200-r1-i1", "limite-3200-r2-i1", "limite-3200-r3-i1", "limite-2800-r2-i1", "limite-2800-r3-i1",
                       "causa-nats-memoria-3200-r1-i1", "causa-nats-memoria-3200-r2-i1", "causa-nats-memoria-3200-r3-i1"]
    assert r["fallo"] == {"carga": 3200, "fallas": 3, "corridas": 3, "falta_la_tercera": False} and r["confirmado"] == 2800
    assert r["causa"]["probada"] == ["nats", "memoria"]
    assert r["causa"]["intentos"][0]["cambios"] == {"NUCLEO_CPU": "0.5", "NATS_MEMORIA": "384m", "NATS_GOMEMLIMIT": "345MiB"}
    assert [c["segundos"] for c in r["corridas"][-3:]] == [600, 600, 900] and [c["segundos"] for c in r["corridas"][5:7]] == [600, 900]


def test_sin_fallas_se_informa_hasta_donde_se_probo(tmp_path):
    r, nombres = limite(tmp_path)
    assert (r["fallo"], r["confirmado"], r["causa"]) == (None, 4800, None) and len(nombres) == 7


def test_una_falla_de_tres_es_inestable_y_se_sigue(tmp_path):
    r, nombres = limite(tmp_path, resultados={"limite-2800-r1-i1": "falla"})
    assert nombres[1:5] == ["limite-2800-r1-i1", "limite-2800-r2-i1", "limite-2800-r3-i1", "limite-3200-r1-i1"]
    assert r["inestables"] == [2800] and r["fallo"] is None and r["confirmado"] == 4800


def test_falla_se_sostiene_y_falla_es_dos_de_tres(tmp_path):
    r, nombres = limite(tmp_path, resultados={"limite-2800-r1-i1": "falla", "limite-2800-r3-i1": "falla"})
    assert r["fallo"] == {"carga": 2800, "fallas": 2, "corridas": 3, "falta_la_tercera": False} and "limite-2800-r4-i1" not in nombres and r["confirmado"] == 2400


def test_el_escalon_de_abajo_tambien_puede_ser_el_que_falla(tmp_path):
    r, nombres = limite(tmp_path, tope=3000, resultados={"limite-2800-r2-i1": "falla", "limite-2800-r3-i1": "falla"})
    assert r["fallo"] == {"carga": 2800, "fallas": 2, "corridas": 3, "falta_la_tercera": False} and r["confirmado"] == 2400
    assert nombres[-1].startswith("causa-nats-memoria-2800")


def test_el_escalon_de_abajo_inestable(tmp_path):
    r, _ = limite(tmp_path, tope=3000, resultados={"limite-2800-r3-i1": "falla"})
    assert (r["fallo"]["carga"], r["inestables"], r["confirmado"]) == (3200, [2800], 2400)


def test_un_pico_no_cuenta_y_se_repite(tmp_path):
    r, nombres = limite(tmp_path, resultados={"limite-2800-r1-i1": "pico", "limite-2800-r2-i1": "pico"})
    assert nombres[1:4] == ["limite-2800-r1-i1", "limite-2800-r2-i1", "limite-2800-r3-i1"] and r["fallo"] is None
    assert [c["resultado"] for c in r["corridas"][1:4]] == ["pico", "pico", "sostiene"]


@pytest.mark.parametrize("resultados", [{f"limite-3200-r{n}-i1": "pico" for n in (1, 2, 3)}, {"limite-3200-r1-i1": "notebook"},
                                        {"limite-3200-r1-i1": "falla", "limite-3200-r2-i1": "falla", "limite-3200-r3-i1": "notebook"}])
def test_el_limite_de_la_notebook_termina_la_busqueda(tmp_path, resultados):
    r, nombres = limite(tmp_path, resultados=resultados)
    assert r["notebook"] == 3200 and r["causa"] is None and r["confirmado"] == 2800
    assert not [n for n in nombres if "4000" in n or n.startswith("causa")]


def test_el_primer_sospechoso_no_alcanza(tmp_path):
    # Frena la CPU de NATS, pero su memoria también está al 90 %: se prueba primero y no alcanza.
    c, f = armar(tmp_path, tope=3000, frena=("nats", "cpu"), demanda=lambda carga: 0.2)
    original = f.correr

    def con_memoria_alta(*a, **k):
        r = original(*a, **k)
        if r["estado"] == "falla":
            r["contenedores"]["nats"]["rss_max_mib"] = 0.9 * r["contenedores"]["nats"]["limite_mib"]
        return r
    c.correr = con_memoria_alta
    c.guardar("generador", {"carga_maxima": 4800})
    r = c.limite()
    assert [(x["servicio"], x["recurso"]) for x in r["causa"]["intentos"]] == [("nats", "memoria"), ("nats", "cpu")] and r["causa"]["probada"] == ["nats", "cpu"]
    # El segundo se prueba solo, sin el primero.
    assert r["causa"]["intentos"][1]["cambios"] == {"NUCLEO_CPU": "0.5", "NATS_CPU": "1.0"}
    assert len([n for n in f.nombres if n.startswith("causa-nats-memoria")]) == 1


def test_sin_causa(tmp_path):
    r, _ = limite(tmp_path, tope=3000, resultados={"causa-nats-memoria-3200-r3-i1": "falla"})
    assert r["causa"]["probada"] is None and r["causa"]["intentos"][0]["resultado"] == "no alcanza: la corrida 3 dio falla"


def test_a_las_cinco_horas_se_informa_lo_que_haya(tmp_path, monkeypatch):
    monkeypatch.setattr(r4, "TOPE_S", 3000)
    r, nombres = limite(tmp_path)
    assert r["llego_al_tope"] and r["confirmado"] is None and len(nombres) == 5


def test_el_tope_despues_de_dos_fallas_informa_la_falla(tmp_path, monkeypatch):
    monkeypatch.setattr(r4, "TOPE_S", 4 * 660)  # 2.400, 2.800 y dos de 3.200
    r, nombres = limite(tmp_path, tope=3000)
    assert nombres[-1] == "limite-3200-r2-i1" and r["llego_al_tope"]
    assert r["fallo"] == {"carga": 3200, "fallas": 2, "corridas": 2, "falta_la_tercera": True} and r["causa"] is None


def test_sospechosos():
    def falla(tramo_1, tramo_2, **uso):
        r = corrida(latencia={"c": {"lectura_a_cola": {"media": tramo_1}, "cola_a_cierre": {"media": tramo_2}, "cierre_a_204": {"media": 5}}})
        for n, c in r["contenedores"].items():
            c |= {"limite_cpu": 1.0, "cpu_nucleos": 0.96 if n in uso.get("cpu", ()) else 0.5, "frenado": 0.99}
            c["rss_max_mib"] = uso.get("memoria", {}).get(n, 0.3) * c["limite_mib"]
        return r
    antes = falla(10, 50)
    cpu = ("nucleo", "nats", "persistencia")
    assert r4.sospechosos([falla(90, 60, cpu=cpu)], antes) == [("nucleo", "cpu"), ("nats", "cpu")]
    assert r4.sospechosos([falla(12, 90, cpu=cpu)], antes) == [("persistencia", "cpu"), ("nucleo", "cpu")]
    assert r4.sospechosos([falla(90, 60, cpu=cpu, memoria={"nats": 0.85})], antes) == [("nats", "memoria"), ("nucleo", "cpu")]
    # Estar frenado no convierte a nadie en sospechoso.
    assert r4.sospechosos([falla(90, 60)], antes) == []
    muerta = falla(90, 60, memoria={"nats": 0.95, "influxdb": 0.2})
    muerta["contenedores"]["influxdb"]["sin_memoria"] = True
    assert r4.sospechosos([muerta], None)[0] == ("influxdb", "memoria")


def test_duplicar_respeta_el_presupuesto():
    assert r4.duplicar(r4.BASE, "nucleo", "cpu") == {"NUCLEO_CPU": "1.0"}
    assert r4.duplicar({}, "nats", "memoria") == reglas.duplicar("nats", "memoria")
    with pytest.raises(ValueError):
        r4.duplicar({"NUCLEO_CPU": "1.5"}, "nucleo", "cpu")


# --- Pregunta 2

def test_perfiles(tmp_path):
    c, f = armar(tmp_path)
    r = c.cpu()
    assert len(f.nombres) == 27 and len(set(f.nombres)) == 27
    assert f.nombres[5:7] == ["cpu-10-600-con-r1-i1", "cpu-10-600-sin-r1-i1"] and f.nombres[14:16] == ["cpu-10-600-sin-r2-i1", "cpu-10-600-con-r2-i1"]
    assert r["explica_la_003"] and r["no_repiten_la_003"] == []
    assert r["grupos"]["0.25 CPU, 1600 ev/s"]["principal"] == "planificador"
    # El costo por evento, solo donde la cuota no se llenó.
    assert set(r["us_por_evento"]) == {"1.0 CPU, 600 ev/s", "1.0 CPU, 2400 ev/s"}
    assert r["us_por_evento"]["1.0 CPU, 600 ev/s"] == [533.3] * 3
    x = r["de_600_a_2400"]
    assert (x["nucleos_a_600"], x["nucleos_a_2400"], x["veces"], x["en_proporcion"]) == (0.32, 0.62, 1.94, False)
    assert r["carga_que_decide"] == 2400 and set(r["candidatos"]) == {"grupo planificador", "grupo http", "grupo nats", "main.(*servidor).recibir"}
    # Todas traen 'reparto', el de las copias del núcleo: no dice si hubo perfil.
    assert all(x["con_perfil"] == ("-con-" in x["nombre"]) for xs in r["corridas"].values() for x in xs)
    assert "cpu" not in r["altera"]["0.5 CPU, 2400 ev/s"] and r["altera"]["1.0 CPU, 600 ev/s"]["cpu"] == 0


def test_si_no_se_repite_no_se_explica_la_003(tmp_path):
    c, _ = armar(tmp_path, demanda=lambda carga: carga / 6000)  # a 1.600 no llena 0,50
    r = c.cpu()
    assert r["no_repiten_la_003"] == ["0.5 CPU, 1600 ev/s", "0.5 CPU, 2400 ev/s"] and not r["explica_la_003"]
    assert r["de_600_a_2400"]["veces"] == 4 and r["de_600_a_2400"]["en_proporcion"]


def test_la_carga_que_decide(tmp_path):
    (tmp_path / "a").mkdir()
    r = armar(tmp_path / "a", demanda=lambda carga: carga / 2000)[0].cpu()  # a 2.400 pide más de 1,00
    assert r["carga_que_decide"] == 600 and r["de_600_a_2400"] is None and set(r["us_por_evento"]) == {"1.0 CPU, 600 ev/s"}
    (tmp_path / "b").mkdir()
    c, _ = armar(tmp_path / "b", demanda=lambda carga: 2)
    r = c.cpu()
    assert r["carga_que_decide"] is None and r["candidatos"] == {} and r["us_por_evento"] == {}
    with pytest.raises(Detener, match="no se corrige nada"):
        c.correccion(1, "base", "cambio")


def test_no_se_calcula_el_costo_con_corridas_que_fallaron(tmp_path):
    c, _ = armar(tmp_path, resultados={"cpu-10-2400-sin-r2-i1": "falla"})
    r = c.cpu()
    assert set(r["us_por_evento"]) == {"1.0 CPU, 600 ev/s"} and r["de_600_a_2400"] is None
    assert r["sin_us_por_evento"]["1.0 CPU, 2400 ev/s"] == ["alguna corrida falló"] and r["sin_us_por_evento"]["0.25 CPU, 1600 ev/s"] == ["la cuota se llenó"]
    x = {x["nombre"]: x for x in r["corridas"]["1.0 CPU, 2400 ev/s"]}
    assert len(x) == 6 and x["cpu-10-2400-sin-r2-i1"]["estado"] == "falla" and "se atrasó" in x["cpu-10-2400-sin-r2-i1"]["motivos"][0]
    assert x["cpu-10-2400-con-r2-i1"] == {"nombre": "cpu-10-2400-con-r2-i1", "con_perfil": True, "estado": "sostiene", "motivos": []}


def test_un_perfil_incompleto_no_explica(tmp_path):
    c, f = armar(tmp_path)
    c.analizar = lambda a: f.analizar(a) | {"cpu_nucleos": 0.1}
    r = c.cpu()
    assert not r["explica_la_003"] and len(r["perfiles_incompletos"]) == 18
    assert r["carga_que_decide"] == 2400 and r["candidatos"] == {}  # sin un perfil completo no se corrige


def test_un_p95_fuera_de_rango_cuenta_como_que_subio():
    inf = float("inf")
    assert r4._dif([inf, 50], [50, 50]) == inf and r4._dif([inf], [inf]) == inf and r4._dif([50], [inf]) == -1


def test_corte_sin_la_cpu_no_propone_el_cambio(tmp_path):
    r = armar(tmp_path, corte={"corte-20ms-r1-i1": {"cpu_por_fase": {"antes": {"total": None}}}})[0].corte()
    assert r["cpu_de_mas_antes_del_corte"] is None and r["aguanta"] and not r["proponer_el_cambio"]


def test_el_tope_cuenta_las_que_no_valen(tmp_path):
    c, _ = armar(tmp_path, resultados={"limite-2400-r1-i1": "no vale"})
    c.guardar("generador", {"carga_maxima": 2400})
    assert c.limite()["horas"] == round((3 * 660 + 960) / 3600, 2)


@pytest.mark.parametrize("gasto,se_queda", [(0.8, True), (0.95, False), (1.2, False)])
def test_correccion(tmp_path, gasto, se_queda):
    c, f = armar(tmp_path, imagenes={"cambio": gasto})
    c.guardar("cpu", {"carga_que_decide": 2400})
    r = c.correccion(1, "base", "cambio")
    assert r["se_queda"] is se_queda and len(f.nombres) == 12
    assert f.nombres[:2] == ["correccion1-10-2400-antes-r1-i1", "correccion1-10-2400-despues-r1-i1"] and f.nombres[4] == "correccion1-10-2400-despues-r2-i1"
    if se_queda:
        assert r["baja"] == pytest.approx(0.2)


def test_la_correccion_no_se_queda_si_pierde_o_si_llena_la_cuota(tmp_path):
    c, _ = armar(tmp_path, imagenes={"cambio": 0.5}, corte={"correccion1-05-2400-despues-r2-i1": {"faltan": 1}})
    c.guardar("cpu", {"carga_que_decide": 2400})
    r = c.correccion(1, "base", "cambio")
    assert not r["se_queda"] and r["motivos"] == ["con 0.5 de CPU a 2400 ev/s falló correccion1-05-2400-despues-r2-i1 (1 faltan), y antes ninguna"]
    (tmp_path / "b").mkdir()
    c, _ = armar(tmp_path / "b", demanda=lambda carga: 1.5, imagenes={"cambio": 0.5})
    c.guardar("cpu", {"carga_que_decide": 2400})
    assert "la cuota se llenó" in c.correccion(1, "base", "cambio")["motivos"][0]


def corregir(raiz, *fallan) -> dict:
    """Un cambio que baja el gasto un 20 %, con algunas corridas que fallan por atraso."""
    c, _ = armar(raiz, imagenes={"cambio": 0.8}, resultados={f"correccion1-{x}-i1": "falla" for x in fallan})
    c.guardar("cpu", {"carga_que_decide": 600})
    return c.correccion(1, "base", "cambio")


@pytest.mark.parametrize("falla", ["10-600-antes-r2", "10-600-despues-r2"])
def test_una_falla_en_la_carga_que_decide_revierte(tmp_path, falla):
    r = corregir(tmp_path, falla)
    assert not r["se_queda"] and r["baja"] is None and len(r["motivos"]) == 1
    assert "no se puede comparar" in r["motivos"][0] and falla in r["motivos"][0] and "se atrasó" in r["motivos"][0]
    assert r["us_antes" if "antes" in falla else "us_despues"][1] is None


def test_una_falla_a_2400_solo_despues_revierte(tmp_path):
    r = corregir(tmp_path, "05-2400-despues-r3")
    assert not r["se_queda"] and len(r["motivos"]) == 1 and "y antes ninguna" in r["motivos"][0] and r["avisos"] == []


@pytest.mark.parametrize("fallan", [["05-2400-antes-r1"], ["05-2400-antes-r1", "05-2400-despues-r2"]])
def test_una_falla_a_2400_tambien_antes_no_cuenta(tmp_path, fallan):
    r = corregir(tmp_path, *fallan)
    assert r["se_queda"] and r["motivos"] == [] and len(r["avisos"]) == 1 and all(x in r["avisos"][0] for x in fallan)
    # Tampoco salva a un cambio que no cumple en la carga que decide.
    assert not corregir_en_otra(tmp_path, *fallan)["se_queda"]


@pytest.mark.parametrize("perdida", [{"faltan": 1}, {"sobran": 1}, {"valor_distinto": 1},
                                     {"generador": {"rechazadas": 1, "atraso_max_ms": 5, "reintentos": 0, "enviados": 9, "previstos": 9, "causa_del_atraso": None}}])
@pytest.mark.parametrize("carga", ["10-600", "05-2400"])
def test_una_perdida_despues_revierte_aunque_haya_fallado_antes(tmp_path, carga, perdida):
    c, _ = armar(tmp_path, imagenes={"cambio": 0.8}, resultados={f"correccion1-{carga}-antes-r1-i1": "falla"}, corte={f"correccion1-{carga}-despues-r2-i1": perdida})
    c.guardar("cpu", {"carga_que_decide": 600})
    r = c.correccion(1, "base", "cambio")
    assert not r["se_queda"] and len(r["motivos"]) == 1 and f"{carga}-despues-r2-i1 (1 " in r["motivos"][0]


def test_una_perdida_solo_antes_no_revierte(tmp_path):
    c, _ = armar(tmp_path, imagenes={"cambio": 0.8}, corte={"correccion1-05-2400-antes-r1-i1": {"faltan": 1}})
    c.guardar("cpu", {"carga_que_decide": 600})
    assert c.correccion(1, "base", "cambio")["se_queda"]


def corregir_en_otra(raiz, *fallan) -> dict:
    (raiz / "otra").mkdir()
    return corregir(raiz / "otra", *fallan, "10-600-despues-r1")


# --- Pregunta 3

def test_corte(tmp_path):
    c, f = armar(tmp_path)
    r = c.corte()
    assert f.nombres == [f"corte-{e}ms-r{n}-i1" for n, es in ((1, (100, 20)), (2, (20, 100)), (3, (100, 20))) for e in es]
    assert r["aguanta"] and r["proponer_el_cambio"] and r["cpu_de_mas_antes_del_corte"] == 0.04 and len(r["corridas"]) == 6


@pytest.mark.parametrize("cambio,aguanta", [({"faltan": 1}, False), ({"sobran": 1}, False), ({"recuperacion_s": 9.0}, True), ({"recuperacion_s": 9.2}, False),
                                            ({"recuperacion_s": None}, False)])
def test_una_corrida_mala_alcanza_para_que_no_aguante(tmp_path, cambio, aguanta):
    r = armar(tmp_path, corte={"corte-20ms-r2-i1": cambio})[0].corte()
    assert r["aguanta"] is aguanta and r["proponer_el_cambio"] is aguanta


# --- La cola

def test_todo_y_despues_no_repite_nada(tmp_path):
    c, f = armar(tmp_path)
    c.todo([])
    assert all((tmp_path / f"{x}.json").exists() for x in ("corta", "generador", "limite", "cpu", "corte"))
    n = len(f.nombres)
    c.todo([])
    assert len(f.nombres) == n


@pytest.mark.parametrize("corrida_cortada", ["generador-6000-30ms-i1", "limite-3200-r2-i1", "causa-nats-memoria-3200-r2-i1", "cpu-05-1600-con-r2-i1", "corte-20ms-r3-i1"])
def test_si_se_corta_sigue_donde_estaba(tmp_path, corrida_cortada):
    entero = tmp_path / "entero"
    entero.mkdir()
    armar(entero, tope=3000)[0].todo([])
    raiz = tmp_path / "cortado"
    raiz.mkdir()
    c, f = armar(raiz, tope=3000)
    correr, comprobar = f.correr, f.comprobar

    def cortar(hacer):
        def g(nombre, *a, raiz=None, **k):
            if nombre == corrida_cortada:
                (raiz / nombre).mkdir()
                raise KeyboardInterrupt  # como apagar la PC: no queda resumen ni error
            return hacer(nombre, *a, raiz=raiz, **k)
        return g
    c.correr, c.comprobar = cortar(correr), cortar(comprobar)
    with pytest.raises(KeyboardInterrupt):
        c.todo([])
    hechas = set(f.nombres)
    c, f = armar(raiz, tope=3000)
    c.todo([])
    assert f.nombres[0] == corrida_cortada[:-1] + "2" and not hechas & set(f.nombres)
    # La conclusión es la misma que sin el corte, salvo el nombre de esa corrida.
    for parte in ("generador", "limite", "cpu", "corte"):
        assert (raiz / f"{parte}.json").read_text(encoding="utf-8").replace(corrida_cortada[:-1] + "2", corrida_cortada) == (entero / f"{parte}.json").read_text(encoding="utf-8")


def test_un_error_no_frena_lo_que_sigue(tmp_path):
    c, f = armar(tmp_path, resultados={"limite-2400-r1-i1": "error", "limite-2400-r1-i2": "error"})
    c.todo([])
    assert not (tmp_path / "limite.json").exists() and (tmp_path / "cpu.json").exists() and (tmp_path / "corte.json").exists()
    assert "algo salió mal" in (tmp_path / "bitacora.txt").read_text(encoding="utf-8") and (tmp_path / "limite-2400-r1-i1" / "error.txt").exists()


def test_un_error_se_repite_una_vez(tmp_path):
    r, nombres = limite(tmp_path, resultados={"limite-2400-r1-i1": "error", "limite-2800-r1-i1": "no vale"})
    assert nombres[:4] == ["limite-2400-r1-i1", "limite-2400-r1-i2", "limite-2800-r1-i1", "limite-2800-r1-i2"] and r["confirmado"] == 4800


def test_los_errores_de_otra_ejecucion_no_agotan_los_intentos(tmp_path):
    resultados = {"limite-2400-r1-i1": "error", "limite-2400-r1-i2": "error", "limite-2400-r1-i3": "error", "limite-2400-r1-i4": "no vale"}
    for ultima in (2, 4):
        with pytest.raises(Detener, match="limite-2400-r1 no valió"):
            limite(tmp_path, resultados=resultados)
        assert (tmp_path / f"limite-2400-r1-i{ultima}").exists() and not (tmp_path / f"limite-2400-r1-i{ultima + 1}").exists()
    # El que no valió por la medición sigue contando; los tres errores, no.
    r, nombres = limite(tmp_path)
    assert nombres[0] == "limite-2400-r1-i5" and r["confirmado"] == 4800
    assert len(list(tmp_path.glob("*/error.txt"))) == 3
    assert "limite-2400-r1-i1: error de una ejecución anterior" in (tmp_path / "bitacora.txt").read_text(encoding="utf-8")


def test_las_que_no_valen_por_la_medicion_siguen_contando(tmp_path):
    malas = {"limite-2400-r1-i1": "no vale", "limite-2400-r1-i2": "no vale"}
    with pytest.raises(Detener):
        limite(tmp_path, resultados=malas)
    c, f = armar(tmp_path)
    with pytest.raises(Detener):
        c.limite()
    assert f.nombres == []


def con_energia(raiz, *despues) -> tuple[Cola, Falso]:
    """La primera corrida termina con despues[0], la segunda con despues[1]... Las demás, enchufadas."""
    c, f = armar(raiz)
    c.guardar("generador", {"carga_maxima": 2400})
    cola_de, medidas = list(despues), []

    def enchufada():
        if len(f.nombres) == len(medidas):  # antes de una corrida
            return "Online"
        medidas.append(1)
        x = cola_de.pop(0) if cola_de else "Online"
        if isinstance(x, Exception):
            raise x
        return x
    c.enchufada = enchufada
    return c, f


@pytest.mark.parametrize("despues,motivo", [("Offline", "a batería"), ("", "sin observación de la energía"), (OSError("powershell"), "sin observación de la energía")])
def test_una_corrida_que_termina_a_bateria_no_vale(tmp_path, despues, motivo):
    c, f = con_energia(tmp_path, despues)
    c.limite()
    assert f.nombres[:2] == ["limite-2400-r1-i1", "limite-2400-r1-i2"] and not list(tmp_path.glob("*/error.txt"))
    assert motivo in (tmp_path / "bitacora.txt").read_text(encoding="utf-8")
    # Al retomar tampoco vale, y no se mide de nuevo.
    c, f = armar(tmp_path)
    assert c.limite()["corridas"][0]["nombre"] == "limite-2400-r1-i2" and f.nombres == []


def test_dos_a_bateria_detienen_la_parte(tmp_path):
    c, _ = con_energia(tmp_path, "Offline", "Offline")
    with pytest.raises(Detener, match="a batería"):
        c.limite()


def test_el_generador_a_bateria_se_repite(tmp_path):
    c, f = con_energia(tmp_path, "Offline")
    assert c.generador()["carga_maxima"] == 4800 and f.nombres[:2] == ["generador-6000-0ms-i1", "generador-6000-0ms-i2"]


@pytest.mark.parametrize("cambio", [{"perfil": None}, {"perfil": {"nucleo_durante": 0.2, "nucleo_fuera": None}}, {"latencia": None}])
def test_una_falla_sin_observaciones_no_vale_y_se_repite(tmp_path, cambio):
    mala = "cpu-025-2400-con-r1-i1"
    c, f = armar(tmp_path, resultados={mala: "falla"}, corte={mala: cambio})
    c.cpu()
    assert f.nombres.count("cpu-025-2400-con-r1-i2") == 1 and len(f.nombres) == 28
    c, f = armar(tmp_path)
    c.cpu()
    assert f.nombres == []


def test_un_perfil_que_no_se_puede_leer_se_repite(tmp_path):
    c, f = armar(tmp_path)

    def analizar(a):
        if a.parent.name == "cpu-05-1600-con-r1-i1":
            raise RuntimeError("go tool pprof: truncado")
        return f.analizar(a)
    c.analizar = analizar
    c.cpu()
    assert "cpu-05-1600-con-r1-i2" in f.nombres


def test_no_empieza_ni_sigue_con_otro_contenedor_o_a_bateria(tmp_path):
    for kw in ({"ajenos": ["telemetry-sql-agent-db-1"]}, {"enchufada": "Offline"}):
        c, f = armar(tmp_path, **kw)
        with pytest.raises(Frenar):
            c.todo([])
        assert f.nombres == []
    c, f = armar(tmp_path)
    c.ajenos = lambda: ["otro"] if len(f.nombres) > 8 else []
    with pytest.raises(Frenar):
        c.todo([])
    assert len(f.nombres) == 9


def test_si_ensayo_encuentra_otro_contenedor_se_frena_todo(tmp_path):
    c, f = armar(tmp_path)
    c.guardar("corta", {})

    def ocupado(*a, **k):
        raise SystemExit("hay otros contenedores en marcha: otro")
    c.comprobar = ocupado
    with pytest.raises(SystemExit):
        c.todo([])
    assert f.nombres == [] and "se frenó: hay otros" in (tmp_path / "bitacora.txt").read_text(encoding="utf-8")


def test_saltear_una_parte(tmp_path):
    c, f = armar(tmp_path)
    c.todo(["corte"])
    assert not [n for n in f.nombres if n.startswith("corte-")] and not (tmp_path / "corte.json").exists()


def test_si_la_prueba_corta_no_pasa_no_se_sigue(tmp_path):
    c, f = armar(tmp_path, resultados={"cpu": "no vale"})
    with pytest.raises(Frenar):
        c.todo([])
    assert not (tmp_path / "generador.json").exists()


def test_no_mide_con_codigo_sin_commit(monkeypatch):
    monkeypatch.setattr(ensayo, "git", lambda *a: " M cmd/nucleo/main.go")
    with pytest.raises(Frenar, match="sin commit"):
        cola.version_del_codigo()


def test_la_version_se_fija_cuando_pasa_la_prueba_corta(tmp_path, monkeypatch):
    version = {"cmd": "a"}
    monkeypatch.setattr(cola, "RESULTADOS", tmp_path)
    monkeypatch.setattr(cola, "version_del_codigo", lambda: dict(version))
    monkeypatch.setattr(ensayo, "construir", lambda **k: None)
    monkeypatch.setattr(ensayo, "docker", lambda *a: "")
    monkeypatch.setattr("sys.argv", ["cola.py"])

    def lanzar(**kw):
        c, f = armar(tmp_path, **kw)
        monkeypatch.setattr(cola, "Cola", lambda raiz: c)
        cola.main()
        return f
    with pytest.raises(Frenar, match="prueba corta"):
        lanzar(resultados={"cpu": "no vale"})
    assert not (tmp_path / "codigo.json").exists()
    time.sleep(1.1)  # cada prueba corta lleva la hora en el nombre
    version["cmd"] = "b"  # se corrige cmd/ y se vuelve a empezar
    lanzar()
    assert json.loads((tmp_path / "codigo.json").read_text(encoding="utf-8")) == {"cmd": "b"} and (tmp_path / "corte.json").exists()
    version["cmd"] = "c"
    with pytest.raises(Frenar, match="el código cambió"):
        lanzar()


# --- Cuentas nuevas de ensayo.py

def test_cpu_en_ventanas_y_por_fase():
    fila = lambda n, hora, cpu: {"contenedor": n, "hora": hora, "uptime": hora + 100, "cpu_ns": int(cpu * 1e9)}
    m = [fila("nucleo", s, 0.2 * s) for s in range(0, 101, 5)] + [fila("nats", s, 0.1 * s) for s in range(0, 101, 5)] + [fila("persistencia", s, 0) for s in range(0, 101, 5)]
    # La base se detiene en 40, vuelve en 60 y su contador arranca de cero.
    m += [fila("influxdb", s, 0.3 * s) for s in range(0, 41, 5)] + [fila("influxdb", s, 0.3 * (s - 60)) for s in range(65, 101, 5)]
    assert ensayo.uso_de_cpu(m, "nucleo", [(20, 40), (60, 80)]) == 0.2
    assert ensayo.uso_de_cpu(m, "nucleo", [(20, 40), (61, 64)]) is None
    f = ensayo.cpu_por_fase(m, "influxdb", 10, 40, 60, 100)
    assert (f["antes"]["total"], f["durante"]["total"], f["despues"]["total"]) == (0.6, 0.3, 0.6) and "influxdb" not in f["durante"]
    p = ensayo.resumir_perfil(m, 60, 80, 0, 100, 60)
    assert (p["desde_s"], p["hasta_s"], p["nucleo_durante"], p["nucleo_fuera"]) == (60, 80, 0.2, 0.2)
