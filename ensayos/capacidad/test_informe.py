"""Las tablas del informe, con corridas inventadas."""

import informe


def fila(nombre, carga, estado="sostiene", segundos=300, espera=100, tipo="capacidad", media=70.0, p95=120, cpu=0.11):
    tramos = {"total": {"media": media, "p95": p95}} | {t: {"media": media / 3} for t, _, _ in informe.TRAMOS}
    return {"nombre": nombre, "tipo": tipo, "carga": carga, "segundos": segundos, "estado": estado, "espera_ms": espera, "motivos": [], "cpu_total": cpu,
            "latencia": {"todas": tramos}, "contenedores": {"nats": {"limite_cpu": 0.5, "limite_mib": 192.0, "rss_max_mib": 96.0}},
            "notebook": {"cpu_por_minuto": [30.0], "frecuencia_segundo_minuto": 200.0, "frecuencia_ultimo_minuto": 200.0}}


def test_un_escalon_sin_confirmar_no_figura_como_confirmado():
    rs = [fila(f"a1-1200-r{n}-i1", 1200) for n in (1, 2, 3)] + [fila("a1-1600-r1-i1", 1600, "falla"), fila("a1-1600-rep-i1", 1600), fila("a1-2400-r1-i1", 2400)]
    escalones = {e["carga"]: e for e in informe.por_escalon(rs, {"a1": {"confirmado": 1200}})}
    assert [c for c, e in escalones.items() if e["confirmado"]] == [1200]
    rs.append(fila("a1-2000-r1-i1", 2000, "no vale"))
    assert 2000 not in {e["carga"] for e in informe.por_escalon(rs, {})}
    assert len(escalones[1600]["corridas"]) == 2  # la que falló y la repetición, las dos
    assert "| Límites de la tesis | 1600 | 2 | 1 |" in informe.tablas(rs, {"a1": {"confirmado": 1200}})


def test_el_resumen_de_la_espera_usa_solo_las_que_tienen_tres_corridas():
    rs = [fila(f"b1-adaptadores-{e}ms-r{n}-i1", 60, espera=e, tipo="latencia", cpu=c) for e, c in ((100, 0.11), (20, 0.16)) for n in (1, 2, 3)]
    rs.append(fila("b1-adaptadores-10ms-r1-i1", 60, espera=10, tipo="latencia"))
    assert list(informe.esperas_60(rs)) == [100, 20]
    assert "| 20 | 3 | 3 | 70,0 | 120 | 0,16 | 0,16 | 0,05 |" in informe.tablas(rs, {})


def test_se_leen_las_conclusiones_agregadas_el_31_12():
    assert {"a1-causa", "b1-20ms"} <= set(informe.TANDAS)
