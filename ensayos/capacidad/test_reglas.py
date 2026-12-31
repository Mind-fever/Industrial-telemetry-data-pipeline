"""python -m pytest ensayos/capacidad   (sin Docker)"""

import copy

import pytest

import reglas


def corrida(**cambios) -> dict:
    """Un escalón de 800 ev/s que se sostiene."""
    r = {
        "carga": 800, "faltan": 0, "sobran": 0, "valor_distinto": 0, "cola_segundo_minuto": 40, "cola_ultimo_minuto": 45,
        "cola_vacia_al_final": True, "generador_termino": True,
        "generador": {"atraso_max_ms": 12, "reintentos": 0, "enviados": 240000, "rechazadas": 0, "causa_del_atraso": ""},
        "contenedores": {n: {"rss_max_mib": 0.3 * m, "limite_mib": m, "frenado": 0.01} for n, (_, m) in reglas.LIMITES.items()},
        "notebook": {"cpu_por_minuto": [40, 45, 45], "frecuencia_segundo_minuto": 200, "frecuencia_ultimo_minuto": 190},
    }
    r = copy.deepcopy(r)
    for k, v in cambios.items():
        if isinstance(v, dict) and k in r:
            for k2, v2 in v.items():
                r[k][k2] = {**r[k][k2], **v2} if isinstance(v2, dict) else v2
        else:
            r[k] = v
    return r


def test_sostiene():
    assert reglas.estado(corrida()) == ("sostiene", [])
    # Justo en los bordes: 24 reintentos en 240.000 son el 0,01 %, y la cola puede crecer un segundo de carga.
    assert reglas.estado(corrida(generador={"reintentos": 24, "atraso_max_ms": 1000}, cola_ultimo_minuto=840))[0] == "sostiene"


@pytest.mark.parametrize("cambio", [
    {"faltan": 1}, {"sobran": 1}, {"valor_distinto": 1}, {"generador": {"rechazadas": 1}}, {"generador": {"reintentos": 25}},
    {"cola_ultimo_minuto": 841}, {"cola_vacia_al_final": False}, {"generador_termino": False},
    {"generador": {"atraso_max_ms": 1001, "causa_del_atraso": "sistema"}},
    {"contenedores": {"nats": {"sin_memoria": True}}}, {"contenedores": {"nucleo": {"reinicios": 1}}},
    {"contadores_distintos": ["leídas 1800, escritas 1799"]},
])
def test_falla(cambio):
    estado, motivos = reglas.estado(corrida(**cambio))
    assert estado == "falla" and len(motivos) == 1


def test_no_vale():
    # El límite del generador no se le carga al sistema, aunque además haya otra falla.
    assert reglas.estado(corrida(generador={"atraso_max_ms": 5000, "causa_del_atraso": "generador"}, faltan=3))[0] == "no vale"
    assert reglas.estado(corrida(sin_observacion=["cola"]))[0] == "no vale"
    # Pero una falla comprobada vale aunque falte otra observación.
    assert reglas.estado(corrida(sin_observacion=["cola"], faltan=3))[0] == "falla"
    assert reglas.estado(corrida(reparto_copias=[0.39, 0.61]))[0] == "no vale"
    assert reglas.estado(corrida(reparto_copias=[0.40, 0.60]))[0] == "sostiene"


def test_una_falla_coincide_con_un_pico():
    r = corrida(generador={"atraso_max_ms": 4281, "causa_del_atraso": "sistema"})
    atrasos = [(9, 930), *((s, 2000) for s in range(10, 21)), (100, 900), *((s, 1500) for s in range(281, 287))]
    picos = [(3.2, 27), (8.8, 100), (14.5, 100), (281.8, 93)]  # como en a1-1600-r1-i1
    assert reglas.coincide_con_pico(r, atrasos, picos)
    assert not reglas.coincide_con_pico(r, atrasos, picos[:3])                # el segundo atraso no tiene pico
    assert not reglas.coincide_con_pico(r, atrasos, [(8.8, 85), (281.8, 85)])  # 85 justo no es un pico
    # Los bordes: 10 s antes o después del comienzo sí, y más lejos no, aunque el atraso siga.
    largo = [(s, 5000) for s in range(50, 200)]
    assert reglas.coincide_con_pico(r, largo, [(40, 90)]) and reglas.coincide_con_pico(r, largo, [(60, 90)])
    assert not reglas.coincide_con_pico(r, largo, [(39.9, 90), (60.1, 90), (120, 99)])
    # Con otro motivo de falla, o sin atraso, no alcanza con el pico.
    assert not reglas.coincide_con_pico(corrida(generador={"atraso_max_ms": 4281}, faltan=1), atrasos, picos)
    assert not reglas.coincide_con_pico(corrida(faltan=1), [], picos)


def test_limite_de_notebook():
    assert reglas.limite_de_notebook(corrida()) == []
    assert reglas.limite_de_notebook(corrida(notebook={"cpu_por_minuto": [85, None, 85]})) == []
    assert len(reglas.limite_de_notebook(corrida(notebook={"cpu_por_minuto": [40, 86, 40]}))) == 1
    assert reglas.limite_de_notebook(corrida(notebook={"frecuencia_ultimo_minuto": 20})) == []  # se informa, no decide


def test_recurso_agotado():
    assert reglas.recurso_agotado(corrida()) is None
    assert reglas.recurso_agotado(corrida(contenedores={"nucleo": {"frenado": 0.049}})) is None
    assert reglas.recurso_agotado(corrida(contenedores={"nucleo": {"frenado": 0.4}, "nats": {"frenado": 0.2}})) == ("nucleo", "cpu")
    # La memoria va antes que la CPU: cerca del límite, Go gasta CPU en liberarla.
    llena = {"nats": {"rss_max_mib": 0.85 * 192, "frenado": 0.1}, "nucleo": {"frenado": 0.4}}
    assert reglas.recurso_agotado(corrida(contenedores=llena)) == ("nats", "memoria")
    muerta = {"nucleo": {"sin_memoria": True}, "nats": {"rss_max_mib": 0.9 * 192}}
    assert reglas.recurso_agotado(corrida(contenedores=muerta)) == ("nucleo", "memoria")
    # failcnt se informa pero no decide: también sube por la caché de archivos.
    assert reglas.recurso_agotado(corrida(contenedores={"influxdb": {"failcnt": 900}})) is None


def test_duplicar_un_solo_limite():
    assert reglas.duplicar("nucleo", "cpu") == {"NUCLEO_CPU": "0.5"}
    assert reglas.duplicar("nats", "memoria") == {"NATS_MEMORIA": "384m", "NATS_GOMEMLIMIT": "345MiB"}
    for servicio in reglas.LIMITES:  # cualquiera entra en el presupuesto
        reglas.duplicar(servicio, "cpu"), reglas.duplicar(servicio, "memoria")


def histograma(**casillas) -> dict:
    ms = {int(k[1:]): n for k, n in casillas.items()}
    return {"casillas_1ms": [ms.get(i, 0) for i in range(max(ms, default=-1) + 1)], "mayores": 0, "negativas": 0,
            "suma_ms": float(sum(k * n for k, n in ms.items()))}


def test_latencia_de_la_diferencia():
    lectura = lambda **c: {t: histograma(**c) for t in reglas.TRAMOS}
    antes = {"modbus-01": lectura(m900=50)}  # el arranque, que se descarta
    despues = {"modbus-01": lectura(m900=50, m30=95, m49=5), "mqtt-01": lectura(m10=100)}
    r = reglas.resumir_latencia(reglas.restar(antes, despues))
    assert r["modbus-01"]["total"] == {"eventos": 100, "negativas": 0, "media": 30.95, "p50": 31, "p95": 31, "p99": 50}
    assert r["todas"]["total"]["eventos"] == 200 and r["todas"]["total"]["p50"] == 11
    with pytest.raises(ValueError):
        reglas.restar(despues, antes)
    assert reglas.percentil({"casillas_1ms": [1], "mayores": 1}, 0.95) == float("inf")


def latencias(p95: dict[int, tuple[float, float]], cpu: dict[int, float] | None = None) -> dict:
    """p95 de (adaptadores, generador) por espera."""
    out = {}
    for espera, valores in p95.items():
        for carga, v in zip(("adaptadores", "generador"), valores):
            out[carga, espera] = corrida(cpu_total=0.11 + (cpu or {}).get(espera, 0), latencia={"x": {"total": {"p95": v}}})
    return out


def test_eleccion():
    # La más alta que llega en las dos cargas, no la más rápida.
    assert reglas.elegir(latencias({100: (112, 105), 50: (62, 60), 20: (35, 33), 10: (25, 24)}))[0] == 20
    assert reglas.elegir(latencias({100: (112, 105), 50: (50, 51), 20: (35, 33), 10: (25, 24)}))[0] == 20
    assert reglas.elegir(latencias({100: (112, 105), 50: (50, 50), 20: (35, 33), 10: (25, 24)}))[0] == 50
    # Ninguna llega, o las que llegan cuestan demasiada CPU: queda 100.
    assert reglas.elegir(latencias({100: (112, 105), 50: (90, 90), 20: (80, 80), 10: (70, 70)}))[0] == 100
    assert reglas.elegir(latencias({100: (112, 105), 50: (62, 60), 20: (35, 33), 10: (25, 24)}, {20: 0.06, 10: 0.09}))[0] == 100
    # Una corrida con pérdidas no se elige.
    c = latencias({100: (112, 105), 50: (62, 60), 20: (35, 33), 10: (25, 24)})
    c["generador", 20]["faltan"] = 1
    assert reglas.elegir(c)[0] == 10


def test_objetivo_en_cada_fuente():
    r = {"latencia": {"modbus-01": {"total": {"p95": 40}}, "mqtt-01": {"total": {"p95": 51}}, "todas": {"total": {"p95": 47}}}}
    assert not reglas.llega_al_objetivo(r)
    assert not reglas.llega_al_objetivo({})
