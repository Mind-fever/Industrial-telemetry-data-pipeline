"""Recorrido mínimo de la v2: los ocho criterios de docs/v2/001-recorrido-minimo/spec.md.

Levanta todo desde cero en un proyecto de Compose propio, con un modelo simulado (no usa cuota).
Tarda unos tres minutos. Se corre con el entorno de Python del agente; ver LEEME.md.
"""

from __future__ import annotations

import json
import os
import re
import subprocess
import sys
import time
import urllib.request
from datetime import datetime, timedelta, timezone
from pathlib import Path

import pytest

TESIS = Path(__file__).resolve().parents[2]
AGENTE = Path(os.getenv("AGENTE_DIR", TESIS.parent / "agente"))
PROYECTO = "prueba-recorrido"
PUERTOS = {"TIMESCALE_PUERTO": "25432", "NATS_PUERTO": "28222", "NUCLEO_PUERTO": "28090"}
ADMIN = f"postgresql://postgres:postgres@127.0.0.1:{PUERTOS['TIMESCALE_PUERTO']}/telemetria"
LECTURA = f"postgresql://agent_ro:clave-de-prueba@127.0.0.1:{PUERTOS['TIMESCALE_PUERTO']}/telemetria"

# Criterio 4. Fijados en la especificación antes de correr la prueba.
CARGA_POR_SEGUNDO = 30
CORTE_SEGUNDOS = 60
PLAZO_PUESTA_AL_DIA = 60

# Tiene que estar antes de importar el agente: pisa lo que diga su .env.
os.environ.update({
    "DATABASE_URL": ADMIN, "DATABASE_URL_RO": LECTURA, "TELEMETRIA_CONECTADA": "true",
    "EMBEDDINGS_FALSOS": "true", "LANGSMITH_TRACING": "false", "LANGCHAIN_TRACING_V2": "false",
})
sys.path.insert(0, str(AGENTE / "src"))

import anyio  # noqa: E402
import psycopg  # noqa: E402
from mcp import ClientSession, StdioServerParameters  # noqa: E402
from mcp.client.stdio import stdio_client  # noqa: E402
from telemetry_agent.embeddings import HashEmbedder  # noqa: E402
from telemetry_agent.tool_graph import ToolAgent  # noqa: E402
from telemetry_agent.tools import build_tools  # noqa: E402


def compose(*args: str, **kw) -> subprocess.CompletedProcess:
    cmd = ["docker", "compose", "-p", PROYECTO, "-f", "docker-compose.yml", "-f", "docker-compose.v2.yml", *args]
    res = subprocess.run(cmd, cwd=TESIS, env={**os.environ, **PUERTOS}, capture_output=True,
                         text=True, encoding="utf-8", timeout=600, **kw)
    assert res.returncode == 0, f"{' '.join(args)}\n{res.stdout[-2000:]}\n{res.stderr[-2000:]}"
    return res


def esperar(condicion, plazo: float, que: str):
    limite = time.monotonic() + plazo
    while time.monotonic() < limite:
        valor = condicion()
        if valor:
            return valor
        time.sleep(0.5)
    pytest.fail(f"No se cumplió en {plazo} s: {que}")


def observador_suscripto() -> bool:
    url = f"http://127.0.0.1:{PUERTOS['NATS_PUERTO']}/connz?subs=1"
    conexiones = json.load(urllib.request.urlopen(url, timeout=5))["connections"]
    return any("telemetria.>" in c.get("subscriptions_list", []) for c in conexiones)


def nada_pendiente() -> bool:
    """El stream quedó vacío y sin mensajes entregados sin confirmar. Sin esto, un evento que la base
    rechaza una y otra vez pasaría inadvertido, porque la tabla se ve bien."""
    url = f"http://127.0.0.1:{PUERTOS['NATS_PUERTO']}/jsz?streams=1&consumers=1"
    streams = json.load(urllib.request.urlopen(url, timeout=5))["account_details"][0]["stream_detail"]
    s = next(x for x in streams if x["name"] == "TELEMETRIA")
    return s["state"]["messages"] == 0 and all(c["num_ack_pending"] == 0 for c in s["consumer_detail"])


def rechazos() -> int:
    log = compose("logs", "--no-log-prefix", "persistencia").stdout
    return log.count("rechazado por la base") + log.count("se aíslan uno por uno")


def identidad(e: dict) -> tuple:
    return e["fuente"], e["activo"], e["variable"], e["timestamp"]


def observados() -> list[dict]:
    """Todo lo que pasó por NATS, visto por un suscriptor ajeno a la persistencia."""
    # JSON sin pasar los números de la hora por float: json de Python los lee como enteros exactos.
    return [json.loads(x) for x in compose("logs", "--no-log-prefix", "observador").stdout.splitlines()
            if x.startswith("{")]


def base_responde() -> bool:
    try:
        return consulta("select true") == [(True,)]
    except psycopg.OperationalError:
        return False


def consulta(sql: str, params=()) -> list[tuple]:
    with psycopg.connect(ADMIN) as conn:
        return conn.execute(sql, params).fetchall()


def en_la_base() -> dict[tuple, tuple]:
    filas = consulta("select fuente, activo, variable, ts_ns, valor, unidad from telemetria.mediciones")
    assert len({f[:4] for f in filas}) == len(filas), "hay identidades repetidas en la base"
    return {f[:4]: f[4:] for f in filas}


@pytest.fixture(scope="module", autouse=True)
def sistema():
    compose("--profile", "prueba", "down", "-v", "--remove-orphans")
    try:
        compose("up", "-d", "--build", "--wait", "timescaledb", "nats", "nucleo", "persistencia")
        compose("--profile", "prueba", "up", "-d", "observador")
        esperar(observador_suscripto, 20, "observador suscripto")
        for script in (["scripts/setup_db.py"], ["scripts/ingest_docs.py", "--fake"]):
            subprocess.run([sys.executable, *script], cwd=AGENTE, check=True, capture_output=True)
        # Recién ahora entra el equipo: el observador ve hasta el primer evento.
        compose("up", "-d", "--wait", "simulador-modbus", "adaptador-modbus")
        esperar(lambda: consulta("select count(*) from telemetria.mediciones")[0][0] >= 300, 60, "primeras mediciones")
        yield
    finally:
        if os.getenv("CONSERVAR") != "true":
            compose("--profile", "prueba", "down", "-v", "--remove-orphans")


def rango(ts_ns: int) -> dict[str, str]:
    """Período de un segundo alrededor de un evento, fijo, para que el resultado sea repetible."""
    t = datetime.fromtimestamp(ts_ns // 10**9, timezone.utc)
    return {"desde": t.isoformat(), "hasta": (t + timedelta(seconds=1)).isoformat()}


HERRAMIENTAS = build_tools(HashEmbedder(), telemetry=True)


class ModeloSimulado:
    """Elige lo que le indica la prueba y redacta solo con la evidencia que recibe."""

    def __init__(self, decision: dict, citar: tuple[str, ...] = ()):
        self.decision, self.citar, self.evidencia = decision, citar, ""

    def structured(self, system, user, schema):
        if "action" in schema.model_fields:
            # needed_sources y direct_reason: los pide el agente desde el 30/12/2026.
            return schema(**{"reason": "prueba", "language": "es", "action": "consultar", "needed_sources": list(self.decision),
                             "direct_reason": "no_aplica", **self.decision})
        self.evidencia = user
        numeros = [int(m.group(1)) for m in re.finditer(r"^\[(\d+)\] (.*)$", user, re.M)
                   if any(c in m.group(2) for c in self.citar)]
        # asked: lo pide el agente desde el 01/01/2027. Un dato pedido, y está.
        return schema(asked=[{"what": "el dato", "closest": "el dato", "status": "esta"}],
                      answer="respuesta de prueba", used_evidence=numeros)


def preguntar(modelo: ModeloSimulado, pregunta: str = "¿?"):
    res = ToolAgent(modelo, HERRAMIENTAS).ask(pregunta)
    assert res.error is None, res.error
    return res


async def _por_mcp(nombre: str, args: dict) -> dict:
    servidor = StdioServerParameters(command=sys.executable, args=["-m", "telemetry_agent.mcp_server"],
                                     cwd=str(AGENTE), env={**os.environ, "PYTHONPATH": str(AGENTE / "src")})
    async with stdio_client(servidor) as (r, w), ClientSession(r, w) as sesion:
        await sesion.initialize()
        nombres = [t.name for t in (await sesion.list_tools()).tools]
        assert nombres == [t.name for t in HERRAMIENTAS]
        res = await sesion.call_tool(nombre, args)
        assert not res.is_error, res.content
        return res.structured_content


# ---------------------------------------------------------------------------- criterios
def test_2_y_7_el_dato_es_el_mismo_en_el_evento_la_base_el_grafo_y_mcp():
    evento = next(e for e in observados() if e["activo"] == "equipo-10" and e["variable"] == "temperatura")
    assert evento["timestamp"] % 1000 != 0, "el ejemplo tiene que usar los nanosegundos"
    base = esperar(lambda: en_la_base().get(identidad(evento)), 10, "el evento en la base")
    assert base == (evento["valor"], evento["unidad"])

    args = {"activo": "equipo-10", "variable": "temperatura", **rango(evento["timestamp"])}
    res = preguntar(ModeloSimulado({"consultar_telemetria": [args]}))
    del_grafo = res.tool_calls[0].result
    medida = next(m for m in del_grafo["ultimas"] if m["hora_ns"] == str(evento["timestamp"]))
    assert (medida["valor"], medida["unidad"], medida["fuente"]) == (evento["valor"], evento["unidad"], evento["fuente"])
    assert del_grafo == anyio.run(_por_mcp, "consultar_telemetria", args)


def test_3_repetir_no_duplica_y_un_nanosegundo_distingue():
    ts = 1_767_225_600_123_456_789  # 01/01/2026, lejos de los datos del simulador
    a = {"fuente": "modbus-01", "activo": "equipo-1", "variable": "temperatura", "unidad": "°C", "valor": 1.5, "timestamp": ts}
    b = {**a, "timestamp": ts + 1, "valor": 2.5}  # mismo microsegundo
    antes = consulta("select count(*) from telemetria.mediciones where hora < '2026-02-01'")[0][0]
    assert antes == 0
    # Directo a NATS y sin Nats-Msg-Id: JetStream guarda las tres y la que deduplica es la base.
    for e in (a, a, b):
        compose("run", "--rm", "-T", "nats-box", "nats", "pub", "telemetria.modbus-01", json.dumps(e))
    esperar(lambda: consulta("select count(*) from telemetria.mediciones where hora < '2026-02-01'")[0][0] >= 2, 15, "los dos eventos")
    time.sleep(2)  # da tiempo a que aparezca un duplicado, si lo hubiera
    filas = consulta("select ts_ns, valor from telemetria.mediciones where hora < '2026-02-01' order by ts_ns")
    assert filas == [(ts, 1.5), (ts + 1, 2.5)]
    assert consulta("select count(distinct hora) from telemetria.mediciones where hora < '2026-02-01'") == [(1,)]
    # La repetición también cuenta en el camino normal: el núcleo la acepta y no se duplica.
    lectura = json.dumps({"fuente": "modbus-01", "origen": "holding:0", "valor": 15, "timestamp": ts + 10**9}).encode()
    for _ in range(2):
        pedido = urllib.request.Request(f"http://127.0.0.1:{PUERTOS['NUCLEO_PUERTO']}/lecturas", data=lectura, method="POST")
        assert urllib.request.urlopen(pedido, timeout=5).status == 204
    esperar(lambda: consulta("select count(*) from telemetria.mediciones where ts_ns = %s", (ts + 10**9,)) == [(1,)], 15, "una sola copia")
    esperar(nada_pendiente, 15, "todo confirmado, también los repetidos")
    assert rechazos() == 0


def test_5_sin_datos_el_agente_lo_dice():
    viejo = {"desde": "2020-01-01T00:00:00Z", "hasta": "2020-01-02T00:00:00Z"}
    res = preguntar(ModeloSimulado({"consultar_telemetria": [{"activo": "equipo-1", "variable": "temperatura", **viejo}]}))
    assert "No hay mediciones de temperatura del equipo equipo-1" in res.answer
    assert res.data_sources, "la ausencia también lleva su fuente y su período"
    res = preguntar(ModeloSimulado({"consultar_telemetria": [{"activo": "equipo-99", "variable": "temperatura"}]}))
    assert "puede que el equipo o la variable no existan" in res.answer
    assert "equipo-1" in [d["activo"] for d in res.tool_calls[0].result["disponibles"]]


@pytest.mark.parametrize("sentencia", [
    "insert into telemetria.mediciones select now(), 1, 'a', 'b', 'c', 'd', 1",
    "update telemetria.mediciones set valor = 0",
    "delete from telemetria.mediciones",
    "truncate telemetria.mediciones",
    "drop table telemetria.mediciones",
    "insert into telemetria.metricas values (1, 'a', '{}', '{}')",
    "delete from doc_chunks",
    "create table telemetria.otra (x int)",
    "create table public.otra (x int)",
    "create temp table otra (x int)",
    "select lo_from_bytea(0, 'x')",
    "select * from telemetria.metricas",  # no es escritura: tampoco tiene por qué leerla
    "set role persistencia",
    "set role postgres",
])
def test_6_el_agente_no_puede_escribir(sentencia):
    # Sin la transacción de solo lectura: lo tiene que impedir el permiso del rol.
    with psycopg.connect(LECTURA) as conn, pytest.raises(psycopg.errors.InsufficientPrivilege):
        conn.execute(sentencia)


def test_8_combina_una_medicion_con_el_manual_y_cita_las_dos():
    modelo = ModeloSimulado({
        "consultar_telemetria": [{"activo": "equipo-10", "variable": "temperatura"}],
        "buscar_manuales": [{"consulta": "alarmas de temperatura umbrales de referencia grados"}],
    }, citar=("consultar_telemetria", "procedimiento_respuesta_alarmas.pdf, pagina 4"))
    res = preguntar(modelo, "¿Qué temperatura tiene el equipo-10 y qué dice el procedimiento sobre ese valor?")
    assert [d.tool for d in res.data_sources] == ["consultar_telemetria"]
    assert "ultima medicion 20" in res.data_sources[0].detail  # la cita lleva su fecha
    assert [(s.archivo, s.pagina) for s in res.sources] == [("procedimiento_respuesta_alarmas.pdf", 4)]
    ultima = res.tool_calls[1 if res.tool_calls[0].tool == "buscar_manuales" else 0].result["ultimas"][0]
    assert str(ultima["valor"]) in modelo.evidencia and "80 a 85 grados" in modelo.evidencia
    assert res.decisions[0].tools == ["buscar_manuales", "consultar_telemetria"]


def test_4_un_corte_de_la_base_no_pierde_eventos():
    """Va último: al final detiene el equipo para cerrar el conjunto de eventos."""
    compose("stop", "timescaledb")
    antes, inicio = len(observados()), time.monotonic()
    time.sleep(CORTE_SEGUNDOS)
    durante, duracion = len(observados()) - antes, time.monotonic() - inicio
    assert durante >= 0.9 * CARGA_POR_SEGUNDO * CORTE_SEGUNDOS, f"solo entraron {durante} eventos en el corte"
    compose("start", "timescaledb")
    vuelta = time.monotonic()
    compose("stop", "adaptador-modbus", "simulador-modbus")

    vistos = {identidad(e): (e["valor"], e["unidad"]) for e in observados()}
    # Un solo plazo, desde la orden de arrancar la base.
    esperar(lambda: base_responde() and nada_pendiente() and len(en_la_base()) >= len(vistos),
            PLAZO_PUESTA_AL_DIA - (time.monotonic() - vuelta), "ponerse al día después del corte")
    assert rechazos() == 0
    print(f"\ncorte de {duracion:.0f} s: {durante} eventos; {len(vistos)} en total; al día en {time.monotonic() - vuelta:.0f} s")
    assert en_la_base() == vistos  # los mismos eventos, con el mismo valor y la misma unidad: ni faltan ni sobran
    log = compose("logs", "--no-log-prefix", "persistencia").stdout
    assert "telemetria: escritura fallida" in log, "la persistencia no llegó a notar el corte: la prueba no probó nada"
    adaptador = compose("logs", "--no-log-prefix", "adaptador-modbus").stdout
    assert int(re.findall(r"descartadas=(\d+)", adaptador)[-1]) == 0
