"""Las tablas y la figura de la 004, sobre lo que deja la cola con el sistema inventado de test_cola.py. Todo en carpetas temporales."""

import pytest

import informe_004 as inf
import reglas_004 as r4
from test_cola import armar


def informe(raiz, sin=(), **kw) -> str:
    c, _ = armar(raiz, **kw)
    c.todo(list(sin))
    return inf.tablas(*inf.leer(raiz))


def test_todo_bien(tmp_path):
    t = informe(tmp_path, tope=3000)
    assert "Corridas: 45. Válidas: 45. No valen: 0. Con error del script: 0. Cortadas: 0." in t and "Corridas que no cuentan" not in t
    assert "El primer escalón que falló dos veces es 3.200 ev/s: falló 3 de 3." in t and "Capacidad confirmada, 3 de 3: 2.800 ev/s." in t
    assert "Causa probada: la memoria de NATS." in t and "NATS_MEMORIA=384m" in t
    assert "Carga máxima del ensayo: 4.800 ev/s" in t
    assert "| 1,00 de CPU, 600 ev/s | 533,3, 533,3, 533,3 |" in t and "| 0,25 de CPU, 1.600 ev/s | no se calcula: la cuota se llenó |" in t
    assert "No se concluye si creció en proporción" in t and "La espera de 20 ms aguantó el corte" in t
    assert "Sin terminar" not in t and "None" not in t and "| inf |" not in t and "nan" not in t


def test_sin_falla_hasta_4800(tmp_path):
    t = informe(tmp_path, sin=["cpu", "corte"])
    assert "Ningún escalón falló dos veces hasta 4.800 ev/s" in t and "No se encontró el límite" in t and "Causa" not in t
    assert t.count(inf.SIN_TERMINAR) == 2


def test_escalon_inestable(tmp_path):
    t = informe(tmp_path, sin=["cpu", "corte"], resultados={"limite-2800-r1-i1": "falla"})
    assert "Inestables, con una falla y dos sostenidas: 2.800 ev/s." in t and "Capacidad confirmada, 3 de 3: 4.800" in t


@pytest.mark.parametrize("corridas,esperado", [(4, ["falló 2 de 2", "La tercera corrida no se hizo: se llegó al tope de 5 h", "La causa no se llegó a probar"]), (2, ["Ningún escalón falló dos veces hasta 2.800"]),
                                               (8, ["falló 3 de 3", "sin terminar", "la prueba no se terminó"])])
def test_tope_de_5_horas(tmp_path, monkeypatch, corridas, esperado):
    monkeypatch.setattr(r4, "TOPE_S", corridas * 660)
    t = informe(tmp_path, sin=["cpu", "corte"], tope=3000)
    assert all(x in t for x in [*esperado, "Se llegó al tope de 5 h: lo que sigue"])


def test_causa_no_identificada(tmp_path):
    (tmp_path / "a").mkdir()
    t = informe(tmp_path / "a", sin=["cpu", "corte"], tope=3000, demanda=lambda c: 0.2, resultados={"causa-nats-memoria-3200-r3-i1": "falla"})
    assert "Al duplicar solo la memoria de NATS: no alcanza: la corrida 3 dio falla." in t and "Causa no identificada. Puede ser la suma" in t
    assert inf._conclusion_causa({"probada": None, "intentos": []}) == ["Causa no identificada: ningún servicio llegó al 85 % de su memoria ni al 95 % de su CPU."]


def test_limite_de_la_notebook(tmp_path):
    t = informe(tmp_path, sin=["cpu", "corte"], resultados={"limite-3200-r1-i1": "falla", "limite-3200-r2-i1": "falla", "limite-3200-r3-i1": "notebook"})
    assert "falló 2 de 2" in t and "La tercera corrida no cuenta: el límite fue de la notebook" in t and "A 3.200 ev/s el límite fue de la notebook" in t


def test_perfil_incompleto_y_corridas_que_fallaron(tmp_path):
    c, f = armar(tmp_path, resultados={"cpu-10-2400-sin-r2-i1": "falla"})
    c.analizar = lambda a: f.analizar(a) | ({"cpu_nucleos": 0.1} if "cpu-05-1600" in str(a) else {})
    c.todo(["limite", "corte"])
    t = inf.tablas(*inf.leer(tmp_path))
    assert "Perfil incompleto, con menos del 90 % de la CPU del cgroup: cpu-05-1600-con-r1-i1" in t and "| incompleto |" in t
    assert "El perfil no se usa para explicar la 003, porque está incompleto" in t and "Con 0,50 de CPU, 1.600 ev/s, el grupo" not in t
    assert "No se sostuvieron: cpu-10-2400-sin-r2-i1." in t and "| 1,00 de CPU, 2.400 ev/s | no se calcula: alguna corrida falló |" in t
    assert "La comparación de 600 a 2.400 ev/s no se hizo" in t


def test_corridas_que_no_valen_errores_y_cortadas(tmp_path):
    c, f = armar(tmp_path, resultados={"limite-2400-r1-i1": "error", "limite-2800-r1-i1": "no vale", "cpu-025-1600-con-r1-i1": "falla"}, corte={"cpu-025-1600-con-r1-i1": {"perfil": None}})
    analizar = f.analizar
    c.analizar = lambda a: analizar(a) if a.parent.name != "cpu-05-1600-con-r1-i1" else 1 / 0
    (tmp_path / "corte-100ms-r1-i1").mkdir()  # se cortó a la mitad
    c.enchufada = lambda: "Offline" if f.nombres and f.nombres[-1] == "corte-20ms-r1-i1" and not (tmp_path / "corte-20ms-r1-i1" / "energia.json").exists() else "Online"
    c.todo([])
    t = inf.tablas(*inf.leer(tmp_path))
    assert "No valen: 4. Con error del script: 1. Cortadas: 1." in t
    for x in ("| limite-2400-r1-i1 | error | RuntimeError: compose up: algo salió mal |", "| limite-2800-r1-i1 | no vale | cola |", "| corte-100ms-r1-i1 | cortada |", "| corte-20ms-r1-i1 | no vale | la PC terminó la corrida a batería",
              "| cpu-025-1600-con-r1-i1 | no vale | falta el perfil completo", "| cpu-05-1600-con-r1-i1 | no vale | la cola no la usó"):
        assert x in t


def test_todos_los_perfiles_incompletos(tmp_path):
    c, f = armar(tmp_path)
    c.analizar = lambda a: f.analizar(a) | {"cpu_nucleos": 0.01}
    c.cpu()
    rs, partes = inf.leer(tmp_path)
    t = inf.tablas(rs, partes)
    assert "No se corrige nada: la carga que decide es 2.400 ev/s, y ahí el perfil está incompleto." in t and "No hay candidatos" not in t and "| completo |" not in t
    assert "| 1,00 de CPU, 600 ev/s | 533,3, 533,3, 533,3 |" in t and "No se concluye si creció" in t  # salen del cgroup, no del perfil
    inf.figura(rs, partes, tmp_path / "f.png")
    assert (tmp_path / "f.png").stat().st_size > 10_000


def test_el_tope_lo_puso_el_generador(tmp_path):
    t = informe(tmp_path, sin=["cpu", "corte"], generador=3600, resultados={"limite-2400-r1-i1": "falla"})
    assert "el tope de 2.880 ev/s es suyo, no del sistema" in t and "Capacidad confirmada, 3 de 3: 2.800" in t and "dos sostenidas: 2.400 ev/s" in t
    (tmp_path / "b").mkdir()
    assert "es suyo" not in informe(tmp_path / "b", sin=["cpu", "corte"])


def test_el_corte_que_no_cumple(tmp_path):
    t = informe(tmp_path, sin=["limite", "cpu"], corte={"corte-20ms-r2-i1": {"recuperacion_s": None, "faltan": 7}})
    assert "La espera de 20 ms no cumplió" in t and "corte-20ms-r2-i1: 7 faltan" in t and "No se cumple la regla" in t


def test_correccion(tmp_path):
    c, _ = armar(tmp_path, imagenes={"cambio": 0.8})
    c.guardar("cpu", {"carga_que_decide": 2400, "corridas": {}})
    c.correccion(1, "base", "cambio")
    assert "El cambio se queda." in "\n".join(inf.conclusion_correccion(inf.leer(tmp_path)[1]["correccion1"]))


@pytest.mark.parametrize("caso", ["completo", "malo", "a medias"])
def test_figura(tmp_path, caso):
    kw = {"completo": {"tope": 3000}, "a medias": {}, "malo": {"tope": 3000, "demanda": lambda c: 0.2, "corte": {"corte-20ms-r2-i1": {"recuperacion_s": None}},
          "resultados": {"limite-2800-r1-i1": "pico", "causa-nats-memoria-3200-r2-i1": "falla"}}}[caso]
    c, f = armar(tmp_path, **kw)
    if caso == "malo":
        c.analizar = lambda a: f.analizar(a) | ({"cpu_nucleos": 0.01} if "cpu-05-1600" in str(a) else {})
    c.todo(["cpu", "corte"] if caso == "a medias" else [])
    for idioma in ("es", "en"):
        inf.figura(*inf.leer(tmp_path), tmp_path / f"{idioma}.png", idioma)
        assert (tmp_path / f"{idioma}.png").stat().st_size > 20000


def test_las_corridas_de_la_regla_anterior_no_se_cuentan(tmp_path):
    (tmp_path / r4.REGLA_ANTERIOR).mkdir()
    armar(tmp_path / r4.REGLA_ANTERIOR, generador=4000)[0].generador()
    t = informe(tmp_path, sin=["limite", "cpu", "corte"])
    assert "Corridas: 2. Válidas: 2." in t and "generador-3600" not in t and "Cortadas: 0" in t
    assert "| generador-6000-0ms-i1 | 5 | 5 | 0 |" in t  # el atraso del arranque y el del resto, por separado
