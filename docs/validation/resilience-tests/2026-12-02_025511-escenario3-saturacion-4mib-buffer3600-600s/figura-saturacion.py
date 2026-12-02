# Figura 12.2 de A12 (resilience-tests.md, 12.5): la saturación controlada del
# escenario 3, en tres paneles con el mismo eje de tiempo, en minutos desde la
# orden del corte.
#   1. Ocupación de TELEMETRIA (/jsz, streams.csv) y su capacidad.
#   2. Lecturas pendientes de cada adaptador (muestras de métricas capturadas en
#      el bus, metricas-bus.txt) y la capacidad del buffer.
#   3. Aumento de descartadas de cada adaptador desde el inicio de la corrida
#      (contadores-inicio.csv), con las mismas muestras.
# Las órdenes de corte (corte.csv) y de restablecimiento (hitos.csv) se marcan
# con líneas verticales. La capacidad del buffer sale de la configuración que
# registró el orquestador (linea-de-tiempo.csv), no está escrita en el script.
#
# Lee solo archivos de la carpeta de la corrida y no los cambia. No sobrescribe
# la imagen: para comparar, usar otra salida. Desde la raíz del repositorio:
#
#   python docs/validation/resilience-tests/2026-12-02_025511-escenario3-saturacion-4mib-buffer3600-600s/figura-saturacion.py
#   python docs/validation/resilience-tests/2026-12-02_025511-escenario3-saturacion-4mib-buffer3600-600s/figura-saturacion.py --salida otra.png
#
# Generada con Python 3.12.7 y matplotlib 3.9.2.
import argparse
import csv
import datetime
import json
import re
from pathlib import Path

import matplotlib

matplotlib.use('Agg')
import matplotlib.pyplot as plt

CARPETA = Path(__file__).resolve().parent
ADAPTADORES = {'adaptador-modbus-01': 'Modbus (adaptador-modbus-01)', 'adaptador-mqtt-01': 'MQTT (adaptador-mqtt-01)'}
COLORES = {'adaptador-modbus-01': '#1f77b4', 'adaptador-mqtt-01': '#d62728'}
# Las dos series casi coinciden: Modbus va gruesa y continua, MQTT fina y
# discontinua encima, para que se vean las dos.
TRAZOS = {'adaptador-modbus-01': dict(linewidth=3.0, linestyle='-'), 'adaptador-mqtt-01': dict(linewidth=1.2, linestyle='--')}


def leer_csv(nombre):
    with open(CARPETA / nombre, encoding='utf-8-sig', newline='') as f:
        return list(csv.DictReader(f))


def ns_de_hora(texto):
    # Horas con milisegundos y zona (2026-12-02T02:57:36.113-03:00).
    d = datetime.datetime.fromisoformat(texto)
    return int(d.timestamp() * 1000) * 1_000_000


def unica(filas, campo, valor):
    encontradas = [f for f in filas if f[campo] == valor]
    if len(encontradas) != 1:
        raise SystemExit(f'Se esperaba una fila con {campo} = {valor} y hay {len(encontradas)}')
    return encontradas[0]


def main():
    p = argparse.ArgumentParser()
    p.add_argument('--salida', default=str(CARPETA / 'figura-saturacion.png'))
    salida = Path(p.parse_args().salida)
    if salida.exists():
        raise SystemExit(f'{salida} ya existe y no se sobrescribe; usar --salida con otra ruta')

    corte = int(unica(leer_csv('corte.csv'), 'paso', 'Orden del corte')['instante_ns'])
    rest = ns_de_hora(unica(leer_csv('hitos.csv'), 'hito', 'Orden de restablecimiento')['instante'])

    def minutos(ns):
        return (ns - corte) / 60e9

    # Capacidad del buffer: la que el orquestador leyó de cada adaptador.
    capacidades = set()
    for f in leer_csv('linea-de-tiempo.csv'):
        m = re.search(r'CAPACIDAD_BUFFER=(\d+)', f['detalle'])
        if f['evento'].startswith('Configuración de adaptador-') and m:
            capacidades.add(int(m.group(1)))
    if len(capacidades) != 1:
        raise SystemExit(f'Capacidad del buffer no única en linea-de-tiempo.csv: {capacidades}')
    capacidad = capacidades.pop()

    # Ocupación de TELEMETRIA.
    filas = [f for f in leer_csv('streams.csv') if f['stream'] == 'TELEMETRIA']
    x_stream = [minutos(ns_de_hora(f['hora'])) for f in filas]
    y_stream = [int(f['bytes']) / 2**20 for f in filas]
    maximos = {int(f['max_bytes']) for f in filas}
    if len(maximos) != 1:
        raise SystemExit(f'max_bytes de TELEMETRIA no único: {maximos}')
    max_mib = maximos.pop() / 2**20

    # Descartadas al inicio de la corrida.
    base = {}
    for f in leer_csv('contadores-inicio.csv'):
        if f['componente'] in ADAPTADORES and f['campo'] == 'descartadas':
            base[f['componente']] = int(f['valor'])
    if set(base) != set(ADAPTADORES):
        raise SystemExit(f'Faltan descartadas de inicio: {base}')

    # Muestras de los adaptadores capturadas en el bus, de un solo arranque.
    muestras = {a: [] for a in ADAPTADORES}
    with open(CARPETA / 'metricas-bus.txt', encoding='utf-8-sig') as f:
        for linea in f:
            linea = linea.strip()
            if not linea.startswith('{'):
                continue
            m = json.loads(linea)
            comp = (m.get('etiquetas') or {}).get('componente', '')
            if m.get('medicion') == 'contadores' and comp in muestras:
                muestras[comp].append((m['timestamp'], m['enteros']))
    for a, ms in muestras.items():
        ms.sort(key=lambda t: t[0])
        arranques = {e['arranque'] for _, e in ms}
        if len(arranques) != 1:
            raise SystemExit(f'{a} tiene {len(arranques)} arranques en la corrida: los contadores no son comparables')

    fig, ejes = plt.subplots(3, 1, figsize=(10, 8.5), sharex=True)
    ejes[0].plot(x_stream, y_stream, color='#2ca02c', label='Ocupación de TELEMETRIA (/jsz, cada 5 s)')
    ejes[0].axhline(max_mib, color='gray', linestyle='--', label=f'Capacidad: {max_mib:g} MiB')
    ejes[0].set_ylabel('MiB')
    for a, ms in muestras.items():
        x = [minutos(t) for t, _ in ms]
        ejes[1].plot(x, [e['pendientes'] for _, e in ms], color=COLORES[a], label=ADAPTADORES[a], **TRAZOS[a])
        ejes[2].plot(x, [e['descartadas'] - base[a] for _, e in ms], color=COLORES[a], label=ADAPTADORES[a], **TRAZOS[a])
    ejes[1].axhline(capacidad, color='gray', linestyle='--', label=f'Capacidad del buffer: {capacidad:,} lecturas'.replace(',', '.'))
    ejes[1].set_ylabel('Lecturas pendientes')
    ejes[2].set_ylabel('Descartadas desde el inicio')
    ejes[2].set_xlabel('Minutos desde la orden del corte (muestras de métricas cada 10 s)')
    for eje in ejes:
        eje.axvline(0, color='black', linewidth=1)
        eje.axvline(minutos(rest), color='black', linewidth=1, linestyle=':')
        eje.grid(alpha=0.3)
        eje.legend(loc='center right', fontsize=8)
    ejes[0].set_ylim(top=max_mib * 1.2)
    ejes[0].text(0, max_mib * 1.17, ' orden del corte', va='top', fontsize=8)
    ejes[0].text(minutos(rest), max_mib * 1.17, ' orden de restablecimiento', va='top', fontsize=8)
    fig.suptitle('Escenario 3: TELEMETRIA de 4 MiB y buffer de 3.600 lecturas por adaptador, corte de 600 s', fontsize=11)
    fig.tight_layout()
    fig.savefig(salida, dpi=150)
    print(f'escrita {salida}')


if __name__ == '__main__':
    main()
