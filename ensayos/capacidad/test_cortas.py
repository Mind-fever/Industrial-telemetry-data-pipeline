import pytest

import cortas


def falla():
    raise SystemExit("no hay corriente")


@pytest.mark.parametrize("uno,otro,esta_noche", [(lambda: True, lambda: True, "freno.py --noche 1"), (falla, lambda: True, "freno.py --noche 1"), (lambda: True, falla, "perfil_perf.py"), (lambda: 1 / 0, lambda: False, "ninguna")])
def test_si_una_falla_corre_la_otra(capsys, uno, otro, esta_noche):
    corrio = []
    dio = cortas.main(lambda: None, (("el perfil del núcleo", uno), ("la 005", lambda: corrio.append(1) or otro())))
    assert corrio and len(dio) == 2 and esta_noche in capsys.readouterr().out.split("Esta noche:")[1]


def test_sin_perf_no_corre_ninguna():
    with pytest.raises(SystemExit, match="ninguna de las dos"):
        cortas.main(falla, ())
