"""Los límites que resultan de juntar los archivos de Compose. Usa 'docker compose config', que no levanta nada."""

import json
import os
import subprocess

import pytest

import reglas
import reglas_004 as r4
from ensayo import PROYECTO, REPO


def servicios(*archivos: str, **env: str) -> dict:
    cmd = ["docker", "compose", *sum((["-f", a] for a in archivos), []), "--profile", "ensayo", "config", "--format", "json"]
    r = subprocess.run(cmd, cwd=REPO, env={**os.environ, **env}, capture_output=True, text=True, encoding="utf-8", check=True)
    return json.loads(r.stdout)["services"]


def limites(*archivos: str, **env: str) -> dict:
    s = servicios(*archivos, **env)
    return {n: (float(s[n]["cpus"]), int(s[n]["mem_limit"]) / 2**20, int(s[n]["memswap_limit"]) / 2**20, s[n]["environment"]["GOMEMLIMIT"]) for n in reglas.LIMITES}


TESIS = ["docker-compose.yml"]
ENSAYO = [*TESIS, "docker-compose.ensayo.yml"]
REPARTO = [*ENSAYO, "docker-compose.reparto.yml"]


def test_los_ensayos_usan_los_limites_de_la_tesis():
    tesis = limites(*TESIS)
    assert {n: x[:2] for n, x in tesis.items()} == reglas.LIMITES
    assert limites(*ENSAYO) == tesis
    assert limites(*REPARTO) == tesis


@pytest.mark.parametrize("servicio,recurso,esperado", [
    ("nucleo", "cpu", (0.5, 32, 32, "28MiB")), ("nats", "memoria", (0.5, 384, 384, "345MiB")), ("adaptador-mqtt", "cpu", (0.5, 32, 32, "28MiB"))])
def test_se_duplica_un_solo_limite(servicio, recurso, esperado):
    assert limites(*REPARTO, **reglas.duplicar(servicio, recurso)) == {**limites(*TESIS), servicio: esperado}


def test_los_limites_de_la_004():
    base = {**limites(*TESIS), "nucleo": (0.5, 32, 32, "28MiB")}
    assert limites(*REPARTO, **r4.BASE) == base
    assert limites(*REPARTO, **r4.duplicar(r4.BASE, "nats", "memoria")) == {**base, "nats": (0.5, 384, 384, "345MiB")}


def test_el_perfil_esta_apagado_y_sin_puerto():
    nucleo = servicios(*ENSAYO)["nucleo"]
    assert nucleo["environment"]["PPROF_ESCUCHA"] == nucleo["environment"]["PPROF_POR_SEGUNDO"] == "" and not nucleo.get("ports")
    # El nombre que Compose le da a la imagen que construye: con otro, se mediría una imagen vieja.
    assert nucleo["image"] == f"{PROYECTO}-nucleo"
    assert "PPROF_ESCUCHA" not in servicios(*TESIS)["nucleo"]["environment"]
    assert servicios(*ENSAYO)["generador"]["environment"]["EN_PARALELO"] == "64"
