"""perf sin Docker: leer lo que escribe, cuándo se le cree y el reparto del núcleo."""

import json
import time

import pytest

import ensayo
import inventada as inv
import perf

# El formato sale del código de perf (builtin-script.c y evsel_fprintf.c): una línea por muestra y un cuadro por función, de adentro hacia afuera.
TEXTO = """# inicio_proceso 97012

     17  1000.123456:    5000000 
\tffffffff8110a1b2 finish_task_switch.isra.0 ([kernel.kallsyms])
\tffffffff81c01234 [unknown] ([kernel.kallsyms])
\t          493a2e runtime.futex.abi0 (/componente)
\t          6a1b2c net/http.(*conn).serve (/componente)
\t          491fc1 runtime.goexit.abi0 (/componente)

      1  1000.128456:    5000000 
\t          7a1b2c main.(*servidor).recibir.func1[go.shape.struct { a int (b) }] (/componente (deleted))

# fin
"""


def test_lee_lo_que_escribe_perf():
    a, b = perf.leer(TEXTO.splitlines(keepends=True))
    assert a == perf.Muestra(1000.123456, 5_000_000, ("runtime.futex", "net/http.(*conn).serve", "runtime.goexit"), True)
    assert b.hora == 1000.128456 and not b.en_kernel and b.pila[0].startswith("main.(*servidor).recibir")


def test_una_linea_que_no_entiende_es_un_error():
    with pytest.raises(ValueError, match="no se entiende"):
        perf.leer([*TEXTO.splitlines(), "LOST 12 events!"])


def test_guardar_y_abrir_no_pierde_nada(tmp_path):
    ms = perf.leer(TEXTO.splitlines())
    perf.guardar(ms, tmp_path / "x.gz")
    assert perf.abrir(tmp_path / "x.gz") == ms


def test_terminar_guarda_y_si_falla_no_borra_el_texto(tmp_path):
    (tmp_path / "perf-avisos.txt").write_text("sin permiso", encoding="utf-8")
    (tmp_path / "perf.txt").write_text(TEXTO.replace("# fin", ""), encoding="utf-8")
    with pytest.raises(RuntimeError, match="sin permiso"):
        perf.terminar(tmp_path)
    (tmp_path / "perf.txt").write_text(TEXTO.replace("# fin", "basura\n# fin"), encoding="utf-8")
    with pytest.raises(ValueError):
        perf.terminar(tmp_path)
    assert (tmp_path / "perf.txt").exists()
    (tmp_path / "perf.txt").write_text(TEXTO, encoding="utf-8")
    assert perf.terminar(tmp_path) == {"muestras": 2, "desde": 1000.123456, "hasta": 1000.128456, "proceso_desde": 970.12}
    assert not (tmp_path / "perf.txt").exists() and len(perf.abrir(tmp_path / "perf.json.gz")) == 2


@pytest.mark.parametrize("pila,esperado", [
    (("runtime.futex", "net/http.(*conn).serve", "runtime.goexit"), None),
    (("runtime.futex", "net/http.(*conn).serve"), None),        # cortada, pero ya dice de quién es
    (("runtime.futex",), "sin pila"),
    (("bufio.(*Reader).fill",), "sin pila"),                    # podría ser de HTTP o de NATS
    (("?", "?"), "sin nombre"), ((), "sin nombre"),
    (("?", "runtime.goexit"), None),
])
def test_cuando_no_se_sabe_de_quien_es(pila, esperado):
    assert perf.problema(pila, perf.marca_del_nucleo) == esperado


def test_esperar_es_trabajo_de_go_y_no_de_quien_espera():
    p = perf.limpia(("runtime.findRunnable", "runtime.schedule", "runtime.park_m", "runtime.mcall", "runtime.gopark", "net/http.(*conn).serve", "runtime.goexit"))
    assert p[-1] == "runtime.mcall" and perf.repartir([perf.Muestra(1, 5, p, False)])["grupos"]["planificador"]["parte"] == 1


def test_reparte_en_los_grupos_de_la_004():
    m = lambda *p, k=False: perf.Muestra(1, 5, p, k)
    x = perf.repartir([m("runtime.futex", "net/http.(*conn).serve", "runtime.goexit", k=True), m("internal/runtime/syscall.Syscall6", "github.com/nats-io/nats.go.(*Conn).flusher", "runtime.goexit"),
                       m("runtime.scanobject", "runtime.gcBgMarkWorker", "runtime.goexit"), m("runtime.memmove")])
    assert {g: v["parte"] for g, v in x["grupos"].items() if v["parte"]} == {"http": .25, "nats": .25, "recolector": .25, "sin_clasificar": .25}
    assert x["grupos"]["http"]["en_el_sistema"] == .25 and x["sin_pila_pct"] == 25 and x["pilas_cortadas_pct"] == 25


def test_cobertura_solo_con_tramos_enteros():
    ms = [perf.Muestra(100 + i * 0.01, 5_000_000, ("a",), False) for i in range(1500)]  # medio núcleo, de 100 a 115
    lecturas = [(98.0 + 5 * i, int(2.5e9 * i)) for i in range(5)]
    ts = perf.cobertura_por_tramo(ms, lecturas)
    assert [t["desde"] for t in ts] == [103, 108] and perf.cobertura(ts) == pytest.approx(100, abs=.5)
    assert perf.cobertura(perf.cobertura_por_tramo(ms[::2], lecturas)) == pytest.approx(50, abs=.5)
    assert perf.cobertura([]) is None and perf.cobertura_por_tramo([], lecturas) == []


def test_el_testigo():
    xs = [{"uptime": 100.0 + i, "us": [1000, 1010, 990, 1000, 5000], "cpu_ns": i * 5_000_000} for i in range(20)]
    assert perf.testigo_en(xs, 103, 108) == 1000 and perf.testigo_en(xs, 103, 104) is None
    assert perf.gasto_del_testigo(xs) == .005 and perf.gasto_del_testigo(xs[:1]) is None


class Graba:
    def __init__(self, contenedor, carpeta, dura):
        self.quien = contenedor, dura

    def cerrar(self):
        return {"de": self.quien}


def test_al_lado_hace_todo_en_orden_y_junta_los_errores(tmp_path, monkeypatch):
    llamadas = []
    monkeypatch.setattr(ensayo, "docker", lambda *a, **k: llamadas.append(a[0]) or "{}\n")
    monkeypatch.setattr(perf.subprocess, "run", lambda *a, **k: None)
    hechas = []
    a = perf.AlLado(tmp_path, time.time(), 1, mirar=("nats", 0, 7), testigo=True, acciones=[(.2, lambda: hechas.append(2)), (.1, lambda: hechas.append(1))], grabar=Graba)
    r = a.cerrar()
    assert hechas == [1, 2] and r["perf"] == {"de": ("v2-capacidad-nats-1", 7)} and len(r["acciones"]) == 3 and (tmp_path / "testigo.jsonl").exists()
    def falla():
        raise RuntimeError("no está el contenedor")
    with pytest.raises(RuntimeError, match="falla: no está el contenedor"):
        perf.AlLado(tmp_path, time.time(), 1, acciones=[(0, falla)]).cerrar()


def test_la_orden_no_cambia_nada_del_que_mira():
    o = perf.orden("x", 30)
    assert "container:x" in o and "--privileged" not in o and "sleep 30" in o[-1] and "-p 1" in o[-1] and "CLOCK_BOOTTIME" in o[-1]
