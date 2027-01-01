#!/bin/sh
# Todas las corridas de la spec, una atrás de otra. Unas 2 h 30 min. Uso: PY=python sh todas.sh
# Se intercalan las condiciones para que un cambio de la estación durante los ensayos no caiga en una sola.
cd "$(dirname "$0")" || exit 1
for x in "timescale 3 1" "timescale 1 1" "timescale 2 1" "influx 3 1" "influx 1 1" "influx 2 1" \
         "timescale 3 2" "timescale 1 2" "timescale 2 2" "timescale 3 3" "timescale 1 3" "timescale 2 3"; do
  set -- $x
  "${PY:-python}" ensayo.py --base "$1" --condicion "$2" --corrida "$3" || echo "FALLO LA CORRIDA $x"
done
