"""La prueba de los perfiles sin Docker: los criterios, y una corrida entera con un sistema inventado."""

import base64
import json
import os
import subprocess

import pytest

import ensayo
import perfil_tic as t


def c(seguido, ratos, lento):
    f = lambda x: list(x) if isinstance(x, tuple) else [x] * 3
    return {("seguido", 100): f(seguido), ("ratos", 100): f(ratos), ("ratos", 20): f(lento), ("seguido", 20): f(99.0)}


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
    def hacer(forma, por_seg):
        p = subprocess.run([str(binario), str(hz or por_seg)], capture_output=True, check=True).stdout
        return {"forma": forma, "por_segundo": por_seg, "segundos": 0.6, "cpu_cgroup_ns": 600_000_000, "kernel": ["CONFIG_HZ=100"], "go": "x", "perfil": base64.b64encode(p).decode()}
    return hacer


def test_lee_un_perfil_de_verdad_a_20_por_segundo(tmp_path, binario):
    x = t.guardar(tmp_path, "ratos-20-r1", inventado(binario)("ratos", 20))
    guardado = json.loads((tmp_path / "ratos-20-r1.json").read_text(encoding="utf-8"))
    assert "perfil" not in guardado and guardado == x and 0 < x["cobertura_pct"] < 150


def test_corrida_entera_y_retomada(tmp_path, binario, monkeypatch):
    # Abrir cada perfil tarda segundos; eso lo prueba el caso de arriba.
    monkeypatch.setattr(t, "periodo_ns", lambda a: 10**9 // int(a.name.split("-")[1]))
    monkeypatch.setattr(t.perfil, "analizar", lambda a: {"cpu_nucleos": 0.9, "segundos": 0.6})
    hechas = []
    def hacer(f, h):
        if len(hechas) == 5:
            raise KeyboardInterrupt
        hechas.append((f, h))
        return inventado(binario)(f, h)
    k = {"ajenos": lambda: [], "enchufada": lambda: "Online", "preparar": lambda: None}
    with pytest.raises(KeyboardInterrupt):
        t.medir(tmp_path, hacer, **k)
    assert hechas[:4] == t.COMBINACIONES and len(list(tmp_path.glob("*.json"))) == 5
    assert "Faltan corridas" in t.resumen(tmp_path)
    t.medir(tmp_path, inventado(binario), **k)
    assert len(list(tmp_path.glob("*.json"))) == 12
    t.medir(tmp_path, None, **k)  # ya está todo: no corre nada
    assert "CONFIG_HZ=100" in t.resumen(tmp_path)


def test_frena_si_el_perfil_no_muestreo_como_se_pidio(tmp_path, binario):
    with pytest.raises(RuntimeError, match="no muestreó a 20"):
        t.guardar(tmp_path, "ratos-20-r1", inventado(binario, hz=100)("ratos", 20))
    assert not list(tmp_path.glob("*.json"))


@pytest.mark.parametrize("ajenos,energia,texto", [(["otro"], "Online", "otros contenedores"), ([], "Offline", "enchufada")])
def test_no_corre_si_la_pc_no_esta_lista(tmp_path, ajenos, energia, texto):
    def nunca(*_):
        raise AssertionError("no tenía que correr")
    with pytest.raises(SystemExit, match=texto):
        t.medir(tmp_path, nunca, lambda: ajenos, lambda: energia, nunca)


def test_el_contenedor_lleva_lo_pedido_y_se_borra(monkeypatch):
    llamadas = []
    monkeypatch.setattr(subprocess, "run", lambda a, **k: llamadas.append(a))
    monkeypatch.setattr(ensayo, "docker", lambda *a, plazo: llamadas.append(a) or "{}")
    t.correr("ratos", 20)
    assert {"FORMA=ratos", "POR_SEG=20", "SEGUNDOS=60"} <= set(llamadas[1])
    assert llamadas[0] == llamadas[2] == ["docker", "rm", "-f", t.IMAGEN]
