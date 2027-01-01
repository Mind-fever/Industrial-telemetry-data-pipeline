"""La prueba de los perfiles sin Docker: los criterios, y una corrida entera con un sistema inventado."""

import base64
import json
import os
import subprocess

import pytest

import ensayo
import perfil_tic as t
from serie import Detener
from test_cola import Falso


BIEN = {"main.trabajoA": 0.69, "main.trabajoB": 0.2, "main.trabajoC": 0.1, "runtime.futex": 0.01}


def c(seguido, ratos, lento):
    f = lambda x: list(x) if isinstance(x, tuple) else [x] * 3
    return dict(zip(t.SIN_CUOTA, map(f, (seguido, ratos, lento, 99.0))))


@pytest.mark.parametrize("datos,esperado", [
    (c(99, 63, 98), "Causa confirmada"),
    (c(90, 55, 90), "Causa confirmada"),
    (c(99, 75, 90), "Causa confirmada"),
    (c(99, 95, 98), "Causa descartada"),
    (c(99, 63, 80), "El tic no alcanza"),
    (c(80, 63, 98), "El problema es otro"),
    (c(80, 95, 98), "El problema es otro"),
    (c(99, 82, 98), "No se concluye"),        # entre 75 y 90 no lo dice ningún criterio
    (c(99, 50, 98), "No se concluye"),
    (c(99, (63, 63, 76), 98), "No se concluye"),  # una sola afuera alcanza
    (c(99, 63, (98, 98, 89)), "No se concluye"),
    (c((99, 99, 89), 63, 98), "No se concluye"),
    (c(99, (63, 63), 98), "Faltan corridas"),
])
def test_criterios(datos, esperado):
    assert t.concluir(datos).startswith(esperado)


@pytest.fixture(scope="module")
def binario(tmp_path_factory):
    b = tmp_path_factory.mktemp("bin") / "juguete.exe"
    fuente = b.with_name("main.go")
    # Un perfil de verdad a la frecuencia pedida, sin cgroup: en Windows no hay.
    fuente.write_text('''package main
import ("os";"runtime";"runtime/pprof";"strconv";"time")
func main(){ h,_:=strconv.Atoi(os.Args[1]); if h!=100 {runtime.SetCPUProfileRate(h)}
 pprof.StartCPUProfile(os.Stdout); for f:=time.Now().Add(600*time.Millisecond); time.Now().Before(f); {}; pprof.StopCPUProfile() }''', encoding="utf-8")
    subprocess.run(["go", "build", "-o", str(b), str(fuente)], check=True, env={**os.environ, "GO111MODULE": "off"})
    return b


def inventado(binario, hz=None):
    def hacer(forma, por_seg, cuota=None, segundos=60):
        p = subprocess.run([str(binario), str(hz or por_seg)], capture_output=True, check=True).stdout
        return {"forma": forma, "por_segundo": por_seg, "segundos": 0.6, "cpu_cgroup_ns": 600_000_000, "cuota": cuota, "kernel": ["CONFIG_HZ=100"], "go": "x", "perfil": base64.b64encode(p).decode()}
    return hacer


def test_lee_un_perfil_de_verdad_a_20_por_segundo(tmp_path, binario):
    x = t.guardar(tmp_path, "ratos-20-r1", inventado(binario)("ratos", 20))
    guardado = json.loads((tmp_path / "ratos-20-r1.json").read_text(encoding="utf-8"))
    assert "perfil" not in guardado and guardado == x and 0 < x["cobertura_pct"] < 150


def test_corrida_entera_y_retomada(tmp_path, binario, monkeypatch):
    # Abrir cada perfil tarda segundos; eso lo prueba el caso de arriba.
    monkeypatch.setattr(t, "periodo_ns", lambda a: 10**9 // int(a.name.split("-")[1]))
    monkeypatch.setattr(t.perfil, "analizar", lambda a: {"cpu_nucleos": 0.9, "segundos": 0.6, "funciones": BIEN})
    hechas = []
    def hacer(f, h, q):
        if len(hechas) == 5:
            raise KeyboardInterrupt
        hechas.append((f, h, q))
        return inventado(binario)(f, h)
    k = {"ajenos": lambda: [], "enchufada": lambda: "Online"}
    with pytest.raises(KeyboardInterrupt):
        t.medir(tmp_path, t.SIN_CUOTA, hacer, **k)
    assert hechas[:4] == t.SIN_CUOTA and len(list(tmp_path.glob("*.json"))) == 5
    assert "Faltan corridas" in t.resumen(tmp_path, tmp_path)
    t.medir(tmp_path, t.SIN_CUOTA, inventado(binario), **k)
    assert len(list(tmp_path.glob("*.json"))) == 12
    t.medir(tmp_path, t.SIN_CUOTA, None, **k)  # ya está todo: no corre nada
    assert "CONFIG_HZ=100" in t.resumen(tmp_path, tmp_path)


def test_frena_si_el_perfil_no_muestreo_como_se_pidio(tmp_path, binario):
    with pytest.raises(RuntimeError, match="no muestreó a 20"):
        t.guardar(tmp_path, "ratos-20-r1", inventado(binario, hz=100)("ratos", 20))
    assert not list(tmp_path.glob("*.json"))


@pytest.mark.parametrize("ajenos,energia,texto", [(["otro"], "Online", "otros contenedores"), ([], "Offline", "enchufada")])
def test_no_corre_si_la_pc_no_esta_lista(tmp_path, ajenos, energia, texto):
    def nunca(*_):
        raise AssertionError("no tenía que correr")
    with pytest.raises(SystemExit, match=texto):
        t.medir(tmp_path, t.SIN_CUOTA, nunca, lambda: ajenos, lambda: energia)


def test_el_contenedor_lleva_lo_pedido_y_se_borra(monkeypatch):
    llamadas = []
    monkeypatch.setattr(subprocess, "run", lambda a, **k: llamadas.append(a))
    monkeypatch.setattr(ensayo, "docker", lambda *a, plazo: llamadas.append(a) or "{}")
    t.correr("ratos", 20)
    t.correr("ratos", 20, 0.25, 180)
    assert {"FORMA=ratos", "POR_SEG=20", "SEGUNDOS=60"} <= set(llamadas[1]) and "--cpus" not in llamadas[1]
    assert {"--cpus", "0.25", "SEGUNDOS=180"} <= set(llamadas[4])
    assert llamadas[0] == llamadas[2] == ["docker", "rm", "-f", t.IMAGEN]


# --- Los criterios del programa con cuota

def una(cobertura=98.0, cpu=0.25, cuota=0.25, partes=(70, 20, 10)):
    return {"cobertura_pct": cobertura, "cpu_cgroup_nucleos": cpu, "cuota": cuota, "cpu_perfil_s": 15.0, "partes_pct": dict(zip(t.PARTES, partes)), "partes_verdaderas_pct": t.PARTES, "kernel": []}


def datos(**cambios):
    """Todo como se espera: a 100 faltan muestras, más con cuota, y a 20 no. cambios reemplaza las 3 corridas de una combinación."""
    d = {}
    for f, h, q in t.SIN_CUOTA + t.CON_CUOTA:
        cob = 98.0 if h == 20 or f != "ratos" else 50.0 if q else 63.0
        d[f, h, q] = cambios.get(t.nombre(f, h, q).replace("-", "_"), [una(cob, q or 0.7, q)] * 3)
    return d


@pytest.mark.parametrize("x,esperado", [
    (una(), []), (una(90), []), (una(110), []),
    (una(89.9), ["registró 89.9 %"]), (una(111), ["registró 111 %"]),
    (una(partes=(64, 24, 12)), ["trabajoA dio 64 % y es 70 %"]),  # completo, pero miente el reparto
])
def test_cuando_sirve_un_perfil(x, esperado):
    assert t.por_que_no_sirve([x]) == esperado


def test_el_reparto_se_mira_en_las_tres_juntas():
    assert not t.por_que_no_sirve([una(partes=(64, 24, 12)), una(partes=(76, 16, 8)), una()])


def test_con_la_cuota_llena():
    r = t.concluir_cuota(datos(), 0.25)
    assert "se reproduce" in r[0] and "no hace perder" in r[1] and r[2:] == ["Sin parar a 20: sirve.", "De a ratos a 20: sirve.", "Por fases a 20: sirve."]
    assert "no se reproduce" in t.concluir_cuota(datos(ratos_100_c025=[una(64)] * 3), 0.25)[0]
    assert "no se reproduce" in t.concluir_cuota(datos(ratos_100_c025=[una(50), una(50), una(63)]), 0.25)[0]
    assert "ya hace perder" in t.concluir_cuota(datos(seguido_100_c050=[una(60, 0.5, 0.5)] * 3), 0.5)[1]
    assert "no coinciden" in t.concluir_cuota(datos(seguido_100_c050=[una(60, 0.5, 0.5), una(95, 0.5, 0.5), una(95, 0.5, 0.5)]), 0.5)[1]
    assert "De a ratos a 20: no sirve" in t.concluir_cuota(datos(ratos_20_c025=[una(98), una(80), una(98)]), 0.25)[3]
    assert t.concluir_cuota(datos(ratos_20_c025=[una(cpu=0.2)] * 3), 0.25) == ["No se concluye: la cuota no se llenó en de a ratos a 20."]
    assert "Faltan" in t.concluir_cuota(datos(ratos_100=[una()]), 0.25)[0]


def test_el_nucleo_se_mide_solo_si_a_20_sirve():
    assert [t.por_que_no_el_nucleo(datos(), q) for q in (None, 0.25, 0.5)] == [[], [], []]
    # Vale también si la causa no quedó confirmada: lo que importa es que a 20 mida bien.
    assert t.por_que_no_el_nucleo(datos(ratos_100=[una(82)] * 3), None) == []
    for q, malo in ((0.25, dict(ratos_20_c025=[una(98), una(80), una(98)])), (None, dict(seguido_20=[una(partes=(50, 30, 20))] * 3)), (0.5, dict(ratos_20_c050=[una(cpu=0.3, cuota=0.5)] * 3)), (None, dict(ratos_20=[una()] * 2)),
                    (0.25, dict(fases_20_c025=[una(partes=(80, 15, 5))] * 3))):  # completo, pero siempre mira el mismo momento
        assert [x for x in (None, 0.25, 0.5) if t.por_que_no_el_nucleo(datos(**malo), x)] == [q]


# --- La prueba corta

def corta(tmp_path, monkeypatch, cobertura=98.0, usa=1.0, partes=(70, 20, 10), viejos=45.0):
    monkeypatch.setattr(t, "guardar", lambda carpeta, n, x: x)
    pedidas = []
    def hacer(f, h, q, s):
        pedidas.append((f, h, q, s))
        return una(cobertura, usa * (q or 2), q, partes)
    t.corta(tmp_path, hacer, lambda c: {"funciona": False}, lambda: [{"nombre": "x", "cobertura_pct": viejos}] * 18)
    return pedidas


def test_la_corta_pasa_y_no_se_repite(tmp_path, monkeypatch):
    assert corta(tmp_path, monkeypatch) == [("seguido", 100, None, 20), ("ratos", 20, 0.25, 180), ("ratos", 20, 0.5, 180)]
    assert json.loads((tmp_path / "corta.json").read_text(encoding="utf-8"))["perf"] == {"funciona": False}
    assert corta(tmp_path, monkeypatch) == []


@pytest.mark.parametrize("malo,texto", [
    ({"cobertura": 58}, "que sí"), ({"partes": (34, 33, 33)}, "reparto falso"), ({"viejos": 95}, "18 perfiles"), ({"usa": 0.7}, "no llenó la cuota")])
def test_la_corta_detiene_todo(tmp_path, monkeypatch, malo, texto):
    with pytest.raises(SystemExit, match=texto):
        corta(tmp_path, monkeypatch, **malo)
    assert not (tmp_path / "corta.json").exists()  # la próxima vez se hace de nuevo


def test_los_18_perfiles_de_la_004_siguen_dando_que_no():
    v = t.guardados_de_la_004()
    assert len(v) == 18 and 43 < min(x["cobertura_pct"] for x in v) and max(x["cobertura_pct"] for x in v) < 63


def test_lee_lo_que_escribe_perf():
    salida = "cpu 1000000000\nhora 100.50\ncpu 1100000000\nhora 100.90\n" + "   5000000     4a1b2c main.trabajoA\n" * 14 + "   5000000     4a1b2d main.trabajoB\n" * 4 + " 5000000 ffffffff81 finish_task_switch.isra.0\n"
    cpu, duro, total, f = t.leer_perf(salida)
    assert (cpu, duro, total, f) == (100_000_000, 400_000_000, 95_000_000, {"trabajoA": 70_000_000, "trabajoB": 20_000_000, "trabajoC": 0})
    with pytest.raises(RuntimeError, match="no dejó muestras"):
        t.leer_perf("cpu 1\nhora 1\ncpu 2\nhora 2\n")


def test_si_perf_no_anda_se_informa_y_no_detiene(tmp_path, monkeypatch):
    def falla(a, **k):
        if a[1] == "build":
            raise subprocess.CalledProcessError(1, a, stderr=b"sin red")
    monkeypatch.setattr(subprocess, "run", falla)
    assert t.probar_perf(tmp_path) == {"funciona": False, "error": "sin red"}


# --- El núcleo

def nucleo(tmp_path, registra=lambda nombre: 0.97, grupos=None):
    pedidas = []
    f = Falso()
    def correr(nombre, *a, **kw):
        pedidas.append((nombre, a[2] if len(a) > 2 else kw["segundos"], kw.get("perfil"), kw.get("perfil_por_seg")))
        return f.correr(nombre, *a, **kw)
    n = t.Nucleo(tmp_path, correr=correr, enchufada=lambda: "Online", ajenos=lambda: [])
    n.pedidas = pedidas
    def analizar(a):
        cpu = json.loads(a.read_text(encoding="utf-8"))["cpu"] * registra(a.parent.name)
        g = grupos or {"http": 0.45, "nats": 0.25, "planificador": 0.2, "json_y_transformacion": 0.1}
        return {"cpu_nucleos": cpu, "segundos": 210, "propias": {}, "funciones": {}, "grupos": {k: {"parte": g.get(k, 0), "nucleos": cpu * g.get(k, 0), "en_el_sistema": 0} for k in t.perfil.GRUPOS}}
    n._analizar = analizar
    return n


@pytest.fixture
def sin_go(monkeypatch):
    monkeypatch.setattr(t, "periodo_ns", lambda a: 10**9 // (100 if "-a100" in a.parent.name else 20))


def test_el_nucleo_entero(tmp_path, monkeypatch, sin_go):
    n = nucleo(tmp_path, lambda nombre: 0.45 if "-a100" in nombre else 0.97)
    monkeypatch.setattr(t.perfil, "analizar", n._analizar)
    n.corta()
    assert [x[1:] for x in n.pedidas] == [(140, 80, 100), (140, 80, 20), (140, 80, 20)]
    x = n.medir()
    largas = n.pedidas[3:]
    assert len(largas) == 27 and {(s, p) for _, s, p, _ in largas} == {(290, 210), (290, 0)}
    assert not x["perfiles_incompletos"] and set(x["reparto"].values().__iter__().__next__()) == {"muestras", "grupos", "gasta_mas", "en_el_sistema"}
    assert all(r["gasta_mas"] == "http" for r in x["reparto"].values())
    texto = t.resumen(tmp_path / "nada", tmp_path)
    assert "45,0 ±" in texto and "97,0 a 97,0 %" in texto
    n.corta()
    n.medir()
    assert len(n.pedidas) == 30  # no se repite nada


def test_la_corta_del_nucleo_detiene_si_acepta_lo_que_esta_mal(tmp_path, monkeypatch, sin_go):
    n = nucleo(tmp_path)
    monkeypatch.setattr(t.perfil, "analizar", n._analizar)
    with pytest.raises(Detener, match="a 100 registró"):
        n.corta()
    assert not (tmp_path / "corta.json").exists()


@pytest.mark.parametrize("registra", [0.8, 1.3])
def test_si_la_corta_falla_con_una_cuota_se_miden_las_demas(tmp_path, monkeypatch, sin_go, registra):
    n = nucleo(tmp_path, lambda nombre: 0.45 if "-a100" in nombre else registra if nombre.startswith("corta-") and "-025-" in nombre else 0.97)
    monkeypatch.setattr(t.perfil, "analizar", n._analizar)
    n.corta()
    x = n.medir()
    assert list(x["sin_conclusion"]) == ["0.25 CPU, 2400 ev/s"] and len(x["reparto"]) == 5
    assert len(n.pedidas) == 3 + 24 and not any(p[0].startswith("nucleo-025-2400") for p in n.pedidas)


@pytest.mark.parametrize("mala,corridas", [("nucleo-05-1600-con-r1", 25), ("nucleo-05-1600-con-r3", 27), ("nucleo-10-600-con-r1", 22), ("nucleo-10-2400-con-r2", 25)])
def test_un_perfil_que_no_sirve_deja_afuera_solo_su_combinacion(tmp_path, monkeypatch, sin_go, mala, corridas):
    n = nucleo(tmp_path, lambda nombre: 0.58 if nombre.startswith(mala) else 0.97)
    monkeypatch.setattr(t.perfil, "analizar", n._analizar)
    x = n.medir()
    (c, por_que), = x["sin_conclusion"].items()
    assert por_que == f"{mala}-i1 registró 58.0 %" and c not in x["reparto"] and len(x["reparto"]) == 5 and not x["perfiles_incompletos"]
    assert len(n.pedidas) == corridas                     # lo que le faltaba a esa no se mide
    assert "sin conclusión: " + mala in t.resumen(tmp_path / "nada", tmp_path)
    n.medir()
    assert len(n.pedidas) == corridas                     # al retomar tampoco


def test_dos_corridas_que_no_valen_dejan_afuera_solo_su_combinacion(tmp_path, monkeypatch, sin_go):
    n = nucleo(tmp_path)
    def analizar(a):
        if a.parent.name.startswith(("nucleo-025-1600-con-r1", "corta-")) and "-a100" not in a.parent.name and "-10-" not in a.parent.name:
            raise ValueError("perfil roto")
        return n._analizar(a) | ({"cpu_nucleos": 0.01} if "-a100" in a.parent.name else {})
    monkeypatch.setattr(t.perfil, "analizar", analizar)
    n.corta()
    x = n.medir()
    assert set(x["sin_conclusion"]) == {"0.25 CPU, 2400 ev/s", "0.25 CPU, 1600 ev/s"} and len(x["reparto"]) == 4
    assert all("no valió: el perfil no se puede leer" in m for m in x["sin_conclusion"].values())


def test_si_ninguna_vale_no_se_guarda_y_se_puede_repetir(tmp_path, monkeypatch, sin_go):
    n = nucleo(tmp_path)
    monkeypatch.setattr(t.perfil, "analizar", lambda a: 1 / 0)
    with pytest.raises(Detener, match="ninguna combinación"):
        n.medir()
    assert not (tmp_path / "nucleo.json").exists()


def test_si_no_sirve_ninguno_lo_dice(tmp_path, monkeypatch, sin_go):
    n = nucleo(tmp_path, lambda nombre: 0.58)
    monkeypatch.setattr(t.perfil, "analizar", n._analizar)
    n.medir()
    texto = t.resumen(tmp_path / "nada", tmp_path)
    assert len(n.pedidas) == 6 and "hace falta otra herramienta" in texto and texto.count("registró 58,0 %") == 6


def rs(http, nats, cpu=0.25):
    resto = [1 - a - b for a, b in zip(http, nats)]
    return [{"gasto": {"cpu_nucleos": cpu, "segundos": 210, "grupos": {g: {"parte": {"http": a, "nats": b, "otros": c}.get(g, 0), "en_el_sistema": 0.1} for g in t.perfil.GRUPOS}}} for a, b, c in zip(http, nats, resto)]


def test_cual_gasta_mas_solo_si_se_distingue():
    x = t.repartir(rs([0.45] * 3, [0.35] * 3))
    assert x["gasta_mas"] == "http" and x["muestras"] == 3150 and 0.02 < x["grupos"]["http"][1] < 0.03
    assert t.repartir(rs([0.42] * 3, [0.39] * 3))["gasta_mas"] is None      # 3 puntos: no alcanza
    assert t.repartir(rs([0.5, 0.5, 0.35], [0.3, 0.3, 0.4]))["gasta_mas"] is None  # en una no ganó


def test_con_una_cuota_que_no_sirve_se_mide_lo_demas(tmp_path, monkeypatch, sin_go):
    n = nucleo(tmp_path, lambda nombre: 0.45 if "-a100" in nombre else 0.97)
    monkeypatch.setattr(t.perfil, "analizar", n._analizar)
    n.corta(())
    x = n.medir(())
    assert set(x["reparto"]) == {"1.0 CPU, 600 ev/s", "1.0 CPU, 2400 ev/s"} and not x["explica_la_003"] and len(n.pedidas) == 2 + 12
    assert "Con 0,25 no se midió" in t.resumen(tmp_path / "nada", tmp_path)


@pytest.mark.parametrize("k", [t.NUCLEO, t.NUCLEO_CORTA])
def test_los_tiempos_dejan_medir_la_cpu_de_afuera(k):
    """Con lecturas del cgroup cada 5,1 s y el perfil que tarda 1 s de más en cerrar, empiece donde empiece la primera."""
    for fase in range(51):
        muestras = [{"contenedor": "nucleo", "hora": fase / 10 + 5.1 * i, "uptime": 5.1 * i, "cpu_ns": i * 10**9} for i in range(80)]
        x = ensayo.resumir_perfil(muestras, k["desde"], k["desde"] + k["perfil_s"] + 1, 0, k["segundos"], 60)
        assert None not in x.values(), fase
