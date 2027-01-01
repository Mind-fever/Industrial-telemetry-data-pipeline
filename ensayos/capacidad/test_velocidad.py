"""La regla de la velocidad de la máquina, contra las corridas guardadas de la 003 y la 004."""

import pytest

import velocidad as v

TRES, CUATRO = v.AQUI / "resultados", v.AQUI / "resultados-004"


def comparar(raiz, unas, otras, servicio):
    return v.comparar(sorted(raiz.glob(f"{unas}-r*-i1")), sorted(raiz.glob(f"{otras}-r*-i1")), servicio)


def test_con_la_misma_velocidad_se_puede():
    x = comparar(CUATRO, "cpu-10-2400-con", "cpu-10-2400-sin", "persistencia")
    assert x["se_puede"] and not x["afuera"]


def test_adentro_de_la_corrida_cambio():
    x = comparar(CUATRO, "cpu-10-600-con", "cpu-10-600-sin", "persistencia")
    assert not x["se_puede"] and len(x["afuera"]) == 6


def test_entre_un_grupo_y_el_otro_cambio():
    x = comparar(CUATRO, "corte-100ms", "corte-20ms", "nucleo")
    assert not x["se_puede"] and "947, 934 contra 743, 738, 738" in x["motivo"] and list(x["afuera"]) == ["corte-100ms-r1-i1"]


def test_en_la_latencia_de_la_003_no_alcanza_con_que_los_promedios_coincidan():
    x = comparar(TRES, "b1-adaptadores-100ms", "b1-adaptadores-20ms", "nucleo")
    assert not x["se_puede"] and "405, 381 contra 376, 383" in x["motivo"] and set(x["afuera"]) == {"b1-adaptadores-100ms-r3-i1", "b1-adaptadores-20ms-r1-i1"}


@pytest.mark.parametrize("raiz,unas,otras,servicio,motivo", [
    (CUATRO, "cpu-10-600-sin", "cpu-10-2400-sin", "nucleo", "cargas son distintas"),
    (CUATRO, "cpu-05-2400-con", "cpu-05-2400-sin", "nucleo", "menos de 2"),      # parece estable porque llenó la cuota
    (TRES, "b1-generador-100ms", "b1-generador-20ms", "nucleo", "menos de 2")])
def test_no_se_puede(raiz, unas, otras, servicio, motivo):
    x = comparar(raiz, unas, otras, servicio)
    assert not x["se_puede"] and motivo in x["motivo"]
