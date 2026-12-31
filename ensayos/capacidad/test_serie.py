"""La serie contra un sistema inventado, y las cuentas de ensayo.py. Sin Docker."""

import json

import pytest

import ensayo
import reglas
import serie
from serie import Detener, Serie
from test_reglas import corrida


class Falso:
    """Sostiene hasta un tope de eventos por segundo, que depende de la CPU del núcleo y de la duración."""

    def __init__(self, tope=900, tope_15_min=None, p95=None, picos=(), topes=None, **cambios):
        self.tope, self.tope_15 = tope, tope_15_min or tope
        self.p95 = p95 or {100: 112, 50: 62, 20: 35, 10: 25}
        self.cambios, self.nombres = cambios, []
        self.picos, self.topes = picos, topes or {}  # corridas con un pico de la notebook, y topes de una corrida en particular

    def __call__(self, nombre, tipo, carga, segundos, espera=100, cambios=None, copias=1, raiz=None, **_):
        self.nombres.append(nombre)
        factor = 2 if copias == 2 or cambios else 1
        n = 60 if carga == "adaptadores" else carga
        r = corrida(carga=n, nombre=nombre, tipo=tipo, cpu_total=0.11, recuperacion_s=4.8,
                    latencia={"todas": {"total": {"p95": self.p95[espera], "media": 0.6 * self.p95[espera]}}}, **self.cambios)
        falla = n > self.topes.get(nombre, factor * (self.tope_15 if segundos == 900 else self.tope))
        if falla:
            r["generador"] |= {"atraso_max_ms": 30000, "causa_del_atraso": "sistema"}
            r["contenedores"]["nucleo"]["frenado"] = 0.6
        r["estado"], r["motivos"] = reglas.estado(r)
        (raiz / nombre).mkdir(parents=True)
        (raiz / nombre / "resumen.json").write_text(json.dumps(r), encoding="utf-8")
        (raiz / nombre / "generador.jsonl").write_text(json.dumps({"series": n}) + "\n" + json.dumps({"segundo": 30, "atraso_max_ms": 30000 if falla else 5}), encoding="utf-8")
        (raiz / nombre / "notebook.csv").write_text(f"segundo,cpu_total_pct,frecuencia_pct_de_la_nominal\n29.0,{99 if nombre in self.picos else 40}.0,200.0\n", encoding="utf-8")
        return r


def test_a1_encuentra_confirma_e_identifica(tmp_path):
    f = Falso(tope=900)
    r = Serie(tmp_path, f).a1()
    assert f.nombres == ["a1-600-r1-i1", "a1-800-r1-i1", "a1-1000-r1-i1", "a1-800-r2-i1", "a1-800-r3-i1"]
    assert (r["confirmado"], r["fallo"], r["agotado"]) == (800, 1000, ("nucleo", "cpu"))


def test_a1_baja_si_no_aguanta_15_minutos(tmp_path):
    f = Falso(tope=900, tope_15_min=700)
    r = Serie(tmp_path, f).a1()
    assert f.nombres[-3:] == ["a1-800-r3-i1", "a1-600-r2-i1", "a1-600-r3-i1"]
    assert (r["confirmado"], r["fallo"]) == (600, 800)


def test_a1_prueba_300_si_falla_600(tmp_path):
    assert Serie(tmp_path, Falso(tope=400)).a1()["confirmado"] == 300


def test_a1_sin_falla(tmp_path):
    r = Serie(tmp_path, Falso(tope=9999)).a1()
    assert (r["confirmado"], r["fallo"], r["agotado"]) == (2400, None, None)


def test_la_falla_de_la_notebook_no_habilita_el_paso_2(tmp_path):
    s = Serie(tmp_path, Falso(tope=900, notebook={"cpu_por_minuto": [90, 91, 95]}))
    r = s.a1()
    assert r["confirmado"] == 800 and r["notebook"] and r["agotado"] is None
    s.a1_causa()
    with pytest.raises(Detener):
        s.a2()


def test_a2_y_a3(tmp_path):
    f = Falso(tope=900)
    s = Serie(tmp_path, f)
    s.a1()
    f.nombres.clear()
    r = s.a1_causa()
    assert f.nombres == ["a1-1000-rep-i1"] and (r["confirmado"], r["desde"], r["se_prueba_la_causa"]) == (800, 1000, True)
    f.nombres.clear()
    r = s.a2()
    assert f.nombres == ["a2-1000-r1-i1", "a2-1200-r1-i1", "a2-1600-r1-i1", "a2-2000-r1-i1", "a2-1600-r2-i1", "a2-1600-r3-i1"]
    assert r["cambios"] == {"NUCLEO_CPU": "0.5"} and r["confirmado"] == 1600 and r["causa_probada"]
    f.nombres.clear()
    r = s.a3("dns")
    assert f.nombres == ["a3-1600-r1-i1", "a3-1600-r2-i1", "a3-1600-r3-i1"] and r["se_reparte"]


def noche(raiz, **kw) -> tuple[Serie, Falso, str]:
    """Como quedó a1: confirmó 1.200 y 1.600 falló con un pico de la notebook."""
    f = Falso(tope=1200, picos=["a1-1600-r1-i1"], **kw)
    s = Serie(raiz, f)
    s.guardar("a1", {"confirmado": 1200} | s.falla(s.una("a1-1600-r1", "capacidad", 1600, 300)))
    f.nombres.clear()
    return s, f, (raiz / "a1.json").read_text(encoding="utf-8")


def test_si_1600_se_sostiene_sube_hasta_que_uno_falle_dos_veces(tmp_path):
    s, f, a1 = noche(tmp_path, topes={"a1-1600-rep-i1": 9999, "a1-2000-rep-i1": 9999})
    r = s.a1_causa()
    assert f.nombres == ["a1-1600-rep-i1", "a1-2000-r1-i1", "a1-2000-rep-i1", "a1-2400-r1-i1", "a1-2400-rep-i1"]
    assert (r["confirmado"], r["desde"], r["agotado"], r["se_prueba_la_causa"]) == (1200, 2400, ("nucleo", "cpu"), True)
    f.nombres.clear()
    r = s.a2()
    assert f.nombres == ["a2-2400-r1-i1", "a2-2400-r2-i1", "a2-2400-r3-i1"] and r["causa_probada"]
    assert (tmp_path / "a1.json").read_text(encoding="utf-8") == a1


def test_si_ninguno_falla_dos_veces_a2_solo_informa(tmp_path):
    s, f, _ = noche(tmp_path, topes={n: 9999 for n in ("a1-1600-rep-i1", "a1-2000-r1-i1", "a1-2400-r1-i1")})
    r = s.a1_causa()
    assert f.nombres == ["a1-1600-rep-i1", "a1-2000-r1-i1", "a1-2400-r1-i1"] and (r["desde"], r["agotado"]) == (1600, None)
    r = s.a2()
    assert r["confirmado"] == 2400 and not r["causa_probada"]
    with pytest.raises(Detener):
        s.a3("dns")


def test_dos_fallas_con_picos_no_prueban_la_causa(tmp_path):
    s, f, _ = noche(tmp_path)
    f.picos.append("a1-1600-rep-i1")
    r = s.a1_causa()
    assert f.nombres == ["a1-1600-rep-i1"] and (r["desde"], r["se_prueba_la_causa"]) == (1600, False)
    assert not s.a2()["causa_probada"]


def test_en_a2_una_falla_con_pico_se_repite_una_sola_vez(tmp_path):
    s, f, _ = noche(tmp_path, topes={"a2-1600-r1-i1": 0, "a2-2000-r1-i1": 0, "a2-2000-rep-i1": 0, "a2-2000-r1-rep-i1": 0})
    f.picos += ["a2-1600-r1-i1", "a2-2000-r1-i1", "a2-2000-r1-rep-i1"]
    s.a1_causa()
    f.nombres.clear()
    assert s.a2()["confirmado"] == 1600
    assert f.nombres == ["a2-1600-r1-i1", "a2-1600-r1-rep-i1", "a2-2000-r1-i1", "a2-2000-r1-rep-i1", "a2-1600-r2-i1", "a2-1600-r3-i1"]


def test_b1_20ms_completa_tres_de_cada_una_intercaladas(tmp_path):
    f = Falso(p95={100: 112, 50: 72, 20: 55, 10: 52})
    s = Serie(tmp_path, f)
    s.b1()
    antes = (tmp_path / "b1.json").read_text(encoding="utf-8")
    f.nombres.clear()
    r = s.b1_20ms()
    assert f.nombres == [f"b1-adaptadores-{e}ms-r{n}-i1" for n in (2, 3) for e in (100, 20)]
    assert len(r["corridas"]) == 6 and r["queda"] == 100
    assert (tmp_path / "b1.json").read_text(encoding="utf-8") == antes


def test_una_tanda_terminada_no_se_pisa(tmp_path, monkeypatch):
    (tmp_path / "a1.json").write_text("{}", encoding="utf-8")
    monkeypatch.setattr(ensayo, "RESULTADOS", tmp_path)
    monkeypatch.setattr("sys.argv", ["serie.py", "a1"])
    with pytest.raises(SystemExit, match="ya terminó"):
        serie.main()


def test_una_serie_cortada_sigue_donde_estaba(tmp_path):
    Serie(tmp_path, Falso()).a1()
    (tmp_path / "a1-800-r3-i1" / "resumen.json").unlink()  # como si se hubiera cortado en esa corrida
    f = Falso()
    assert Serie(tmp_path, f).a1()["confirmado"] == 800
    assert f.nombres == ["a1-800-r3-i2"]


def test_lo_que_no_vale_se_repite_una_vez(tmp_path):
    f = Falso(sin_observacion=["cola"])
    with pytest.raises(Detener):
        Serie(tmp_path, f).a1()
    assert f.nombres == ["a1-600-r1-i1", "a1-600-r1-i2"]


def test_b1_elige_y_confirma_intercalado(tmp_path):
    f = Falso()
    r = Serie(tmp_path, f).b1()
    assert (r["elegida"], r["confirmada"], r["queda"]) == (20, True, 20)
    assert len(f.nombres) == 16
    assert f.nombres[8:12] == ["b1-adaptadores-100ms-r2-i1", "b1-adaptadores-20ms-r2-i1", "b1-adaptadores-100ms-r3-i1", "b1-adaptadores-20ms-r3-i1"]


def test_b1_frena_si_no_se_parece_a_la_tesis(tmp_path):
    with pytest.raises(Detener, match="control"):
        Serie(tmp_path, Falso(p95={100: 200, 50: 62, 20: 35, 10: 25})).b1()


# --- Cuentas de ensayo.py

def test_comparar_evento_por_evento():
    inicio, series, enviados = 1794830400 * 10**9, 7, 7 * 3 + 2  # el envío se cortó en la vuelta 4
    base = {a: ensayo.esperado(inicio, series, enviados, a) for a in (1, 2, 3)}
    assert sum(len(x) for x in base.values()) == enviados
    assert base[1]["velocidad", inicio + 3 * 10**9 + 10**9 // 7] == 1 + 3 / 1024
    leer = lambda activo: base[int(activo.split("-")[1])]
    assert ensayo.comparar(leer, enviados, inicio, series, enviados) == {"esperados": 23, "guardados": 23, "faltan": 0, "sobran": 0, "valor_distinto": 0}
    base = {a: dict(x) for a, x in base.items()}
    base[1].pop(("temperatura", inicio))                 # falta uno
    base[2]["presion", 5] = 1.0                          # sobra uno
    base[3]["temperatura", inicio + 6 * 10**9 // 7] = 9  # y otro cambió
    r = ensayo.comparar(leer, 25, inicio, series, enviados)  # más dos puntos de otra fuente
    assert (r["faltan"], r["sobran"], r["valor_distinto"]) == (1, 3, 1)


def test_contadores_con_el_log_real():
    linea = "2026/12/03 05:00:{:02d} telemetria: ts={} arranque=1 errores_confirmacion=0 escritos={} escrituras_204={} escrituras_fallidas=0"
    log = "\n".join(linea.format(s, (100 + s) * 10**9, 60 * s, 6 * s) for s in (0, 10, 20, 30))
    assert ensayo.escrituras(log, 105, 131) == {"escrituras_por_s": 6.0, "eventos_por_lote": 10.0}
    assert ensayo.escrituras(log, 125, 131) == {}
    assert ensayo.ultimos_contadores(log, "escritos")["escritos"] == 1800
    m = {"leidas": 30, "enviadas": 30, "descartadas": 0, "rechazadas": 0}
    assert ensayo.comparar_contadores(m, m, {"publicadas": 60}, {"escritos": 60}, 60) == []
    assert ensayo.comparar_contadores(m, m, {"publicadas": 60}, {"escritos": 59}, 60) == ["leídas 60, escritas 59"]
    assert ensayo.comparar_contadores({}, {}, {}, {}, 0) == ["no hubo lecturas"]


def test_resumen_de_cgroup():
    fila = lambda hora, cpu, rss: {"hora": hora, "uptime": hora + 1000, "contenedor": "nucleo", "cpu_ns": cpu, "nr_periods": int(hora * 10), "nr_throttled": int(hora),
                                   "throttled_time": 0, "total_rss": rss * 2**20, "failcnt": 0, "oom_kill": 0}
    inspeccion = [{"Id": "x", "HostConfig": {"NanoCpus": 250000000, "Memory": 32 * 2**20}, "RestartCount": 0, "Image": "i",
                   "State": {"OOMKilled": False, "Running": True, "ExitCode": 0}}]
    muestras = [fila(0, 0, 9), fila(20, 10**9, 10), fila(30, 3 * 10**9, 10), fila(60, 3 * 10**9, 28)]
    x = ensayo.resumir_contenedores(muestras, inspeccion, {"x": "nucleo"}, 15, 35)["nucleo"]
    assert (x["cpu_nucleos"], x["frenado"], x["rss_max_mib"], x["limite_cpu"], x["limite_mib"]) == (0.2, 0.1, 28, 0.25, 32)
    assert ensayo.suma_de_subidas([5, 9, 2, 4]) == 8  # se reinició después del 9


def test_no_arranca_con_otros_contenedores(tmp_path, monkeypatch):
    def prohibido(*_, **__):
        raise AssertionError("no tenía que tocar Docker")
    monkeypatch.setattr(ensayo, "docker", lambda *a, **k: "v2-capacidad-nats-1\ntelemetry-sql-agent-db-1\n")
    monkeypatch.setattr(ensayo, "Sistema", prohibido)
    monkeypatch.setattr(ensayo.subprocess, "run", prohibido)
    with pytest.raises(SystemExit, match="telemetry-sql-agent-db-1"):
        ensayo.correr("x", "capacidad", 600, 300, raiz=tmp_path)
    assert not list(tmp_path.iterdir())


def test_la_notebook_incluye_el_ultimo_minuto():
    muestras = [(1000 + s, 95.0 if s >= 240 else 40.0, 200.0) for s in range(0, 300, 5)]
    assert ensayo.resumir_notebook(muestras, 1000, 299.99, 60)["cpu_por_minuto"] == [40, 40, 40, 40, 95]
    assert len(ensayo.resumir_notebook(muestras, 1000, 330, 60)["cpu_por_minuto"]) == 5  # el sexto no está completo
