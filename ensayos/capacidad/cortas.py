"""Las dos pruebas cortas, una después de la otra: la del perfil del núcleo con perf (docs/v2/004) y los controles de la 005.

    python cortas.py

Si una falla, corre igual la otra, y al final muestra las dos. Antes, en 2 minutos, comprueba que perf se pueda leer: las dos lo necesitan, y sin
eso no hay nada que probar.
"""

from __future__ import annotations

import sys
import traceback
from datetime import datetime

import cola
import ensayo
import freno
import perf
import perfil_perf
import perfil_tic


def se_puede_leer() -> None:
    # No mira si el código cambió desde la corta de una de las dos: eso lo mira cada una, y no tiene que frenar a la otra.
    perfil_tic.condiciones(ensayo.ajenos, cola.energia)
    cola.version_del_codigo()
    perf.construir()
    perfil_tic.construir()
    carpeta = perfil_perf.RESULTADOS / f"lector-{datetime.now():%Y%m%d-%H%M%S}"
    x = perfil_perf.evaluar_programa(carpeta, perfil_perf.correr_programa(carpeta, "ratos", None))
    if x["perf"]["mal"]:
        raise RuntimeError(f"perf no mide bien ni el programa más simple: {'; '.join(x['perf']['mal'])}. Quedó en {carpeta}")


def main(leer=se_puede_leer, pruebas=(("el perfil del núcleo", lambda: perfil_perf.main(["--corta"])), ("la 005", lambda: freno.main(["--corta"])))) -> dict[str, bool]:
    sys.stdout.reconfigure(errors="replace")
    try:
        leer()
    except (SystemExit, Exception) as e:
        raise SystemExit(f"No se corrió ninguna de las dos. {e}") from e
    dio = {}
    for nombre, correr in pruebas:
        print(f"\n{datetime.now():%H:%M:%S} == {nombre}", flush=True)
        try:
            dio[nombre] = correr()
        except (SystemExit, Exception) as e:
            dio[nombre] = False
            print(f"{nombre} se cortó: {e}" if isinstance(e, SystemExit) else traceback.format_exc(), flush=True)
    print("\n== En total")
    for nombre, paso in dio.items():
        print(f"{nombre}: {'los controles pasaron' if paso else 'NO pasó'}")
    print("Esta noche: " + ("la 005, python freno.py --noche 1" if dio["la 005"] else "el perfil del núcleo, python perfil_perf.py" if dio["el perfil del núcleo"] else "ninguna de las dos") + "\nAntes de lanzarla, mirá los controles.", flush=True)
    return dio


if __name__ == "__main__":
    main()
