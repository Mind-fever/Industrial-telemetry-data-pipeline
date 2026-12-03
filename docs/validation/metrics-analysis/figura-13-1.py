# Figura 13.1: uso de cada componente del middleware frente a su cuota, en las
# tres corridas nominales de A13. Arriba, la CPU media del intervalo del
# cgroup como porcentaje de la cuota de CPU; abajo, la memoria máxima
# muestreada con docker stats en la ventana nominal como porcentaje del límite
# de memoria. Lee regimen-recursos.csv de cada corrida y no sobrescribe.
# Con --salida escribe en otra ruta (por ejemplo, fuera del repositorio, para
# comparar con la imagen guardada).
#
#   python -X utf8 docs/validation/metrics-analysis/figura-13-1.py
#   python -X utf8 docs/validation/metrics-analysis/figura-13-1.py --salida $env:TEMP\figura-13-1-regenerada.png
import argparse, csv, os
import matplotlib
matplotlib.use('Agg')
import matplotlib.pyplot as plt

AQUI = os.path.dirname(os.path.abspath(__file__))
CORRIDAS = [('Corrida 1', '2026-12-03_005138-regimen-60min-corrida-1-intento-1'),
            ('Corrida 2', '2026-12-03_020200-regimen-60min-corrida-2-intento-1'),
            ('Corrida 3', '2026-12-03_031208-regimen-60min-corrida-3-intento-1')]
COMPONENTES = [('nats', 'NATS'), ('influxdb', 'InfluxDB'), ('adaptador-modbus', 'Adaptador Modbus'),
               ('adaptador-mqtt', 'Adaptador MQTT'), ('nucleo', 'Núcleo'), ('persistencia', 'Persistencia')]
COLORES = ['#2a78d6', '#eb6834', '#1baf7a']   # paleta categórica validada (dataviz), orden fijo
SUPERFICIE, TEXTO, TEXTO2, GRILLA = '#fcfcfb', '#0b0b0b', '#52514e', '#e4e3df'
args = argparse.ArgumentParser()
args.add_argument('--salida', default=os.path.join(AQUI, 'figura-13-1-recursos.png'))
SALIDA = os.path.abspath(args.parse_args().salida)
if os.path.exists(SALIDA):
    raise SystemExit(f'{SALIDA} ya existe y no se sobrescribe')

datos = {}
for nombre, c in CORRIDAS:
    with open(os.path.join(AQUI, c, 'regimen-recursos.csv'), encoding='utf-8-sig', newline='') as f:
        datos[nombre] = {r['servicio']: r for r in csv.DictReader(f)}

fig, ejes = plt.subplots(2, 1, figsize=(8.2, 6.4), facecolor=SUPERFICIE)
paneles = [('cgroup_cpu_media_pct_cuota', 'CPU media en el intervalo del cgroup, % de la cuota de CPU'),
           ('memoria_max_muestreada_pct_limite', 'Memoria máxima muestreada en la ventana nominal, % del límite')]
alto = 0.24
for ax, (campo, titulo) in zip(ejes, paneles):
    ax.set_facecolor(SUPERFICIE)
    for i, (nombre, _) in enumerate(CORRIDAS):
        y = [k + (i - 1) * (alto + 0.02) for k in range(len(COMPONENTES))]
        v = [float(datos[nombre][s][campo]) for s, _ in COMPONENTES]
        ax.barh(y, v, height=alto, color=COLORES[i], label=nombre, edgecolor=SUPERFICIE, linewidth=1)
    ax.set_yticks(range(len(COMPONENTES)))
    ax.set_yticklabels([n for _, n in COMPONENTES], color=TEXTO, fontsize=9)
    ax.invert_yaxis()
    ax.set_xlim(0, 100)
    ax.set_xticks(range(0, 101, 20))
    ax.set_xticklabels([f'{x} %' for x in range(0, 101, 20)], color=TEXTO2, fontsize=8)
    ax.xaxis.grid(True, color=GRILLA, linewidth=0.8)
    ax.set_axisbelow(True)
    for lado in ('top', 'right', 'left'):
        ax.spines[lado].set_visible(False)
    ax.spines['bottom'].set_color(GRILLA)
    ax.tick_params(axis='y', length=0)
    ax.tick_params(axis='x', length=0)
    ax.set_title(titulo, loc='left', color=TEXTO, fontsize=10)
ejes[0].legend(loc='lower right', frameon=False, fontsize=8, labelcolor=TEXTO2)
fig.tight_layout()
fig.savefig(SALIDA, dpi=150, facecolor=SUPERFICIE)
print(SALIDA)
