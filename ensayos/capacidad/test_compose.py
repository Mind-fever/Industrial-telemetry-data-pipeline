"""Los límites que resultan de juntar los archivos de Compose. Usa 'docker compose config', que no levanta nada."""

import json
import os
import subprocess

import pytest

import reglas
from ensayo import REPO


def limites(*archivos: str, **env: str) -> dict:
    cmd = ["docker", "compose", *sum((["-f", a] for a in archivos), []), "--profile", "ensayo", "config", "--format", "json"]
    r = subprocess.run(cmd, cwd=REPO, env={**os.environ, **env}, capture_output=True, text=True, encoding="utf-8", check=True)
    s = json.loads(r.stdout)["services"]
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
