# Fases y pérdida posterior a la orden de restablecimiento del escenario 3 de
# A12 (resilience-tests.md, 12.5 y 12.6). Lee solo archivos de la carpeta de la
# corrida y escribe el resultado en la salida estándar:
#   - primer 503 por stream lleno en el log del núcleo (instante de Docker) y
#     503 por fuente; cambios de estado del núcleo en el log de cada adaptador;
#   - por adaptador, con las muestras de métricas capturadas en el bus
#     (metricas-bus.txt): crecimiento de pendientes entre muestras, primer
#     intervalo con descartes y descartadas antes y después de la orden;
#   - faltantes con timestamp posterior a la orden (persistido.csv) y, en
#     Modbus, lecturas de la red posteriores a la orden (registros-modbus.csv,
#     respuestas completas de 40 registros) contra las correctas del mismo tramo.
# Los segundos se cuentan desde la orden del corte (corte.csv). Desde la raíz
# del repositorio, con Python 3.12:
#
#   python -X utf8 docs/validation/resilience-tests/2026-12-02_025511-escenario3-saturacion-4mib-buffer3600-600s/fases-y-perdida-posterior.py docs/validation/resilience-tests/2026-12-02_025511-escenario3-saturacion-4mib-buffer3600-600s 3600
#
# El segundo argumento es la capacidad del buffer de la corrida. Con -X utf8
# la salida sale en UTF-8 aunque se redirija a un archivo (así se generó
# fases-y-perdida-posterior.txt).
import csv, json, re, sys, os, datetime, collections

c = sys.argv[1]
cap = int(sys.argv[2])

def leer_csv(n):
    with open(os.path.join(c, n), encoding='utf-8-sig', newline='') as f:
        return list(csv.DictReader(f))

def ns_iso(s):
    # 2026-12-02T00:02:15.280-03:00
    d = datetime.datetime.fromisoformat(s)
    return int(d.timestamp() * 1000) * 1000000

corte = int([r for r in leer_csv('corte.csv') if r['paso'] == 'Orden del corte'][0]['instante_ns'])
rest = ns_iso([r for r in leer_csv('hitos.csv') if r['hito'] == 'Orden de restablecimiento'][0]['instante'])
print(f'orden del corte {corte}; orden de restablecimiento {rest}; corte efectivo {(rest - corte) / 1e9:.1f} s')

def s(ns): return (ns - corte) / 1e9

# Primer 503 por stream lleno en el log del núcleo (instante de Docker, UTC).
def ns_docker(linea):
    m = re.match(r'(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d)\.(\d+)Z', linea)
    base = datetime.datetime.fromisoformat(m.group(1) + '+00:00')
    frac = (m.group(2) + '000000000')[:9]
    return int(base.timestamp()) * 1000000000 + int(frac)

primero = None; por_fuente = collections.Counter()
with open(os.path.join(c, 'nucleo-corrida.log'), encoding='utf-8', errors='replace') as f:
    for l in f:
        if 'publicación fallida (503)' in l and 'maximum bytes exceeded' in l:
            t = ns_docker(l)
            if primero is None: primero = (t, l.strip()[:200])
            m = re.search(r'de (\S+?):', l)
            por_fuente[m.group(1) if m else '?'] += 1
print(f'primer 503 por stream lleno: {s(primero[0]):.2f} s desde la orden del corte; total por fuente {dict(por_fuente)}')
for n in ('adaptador-modbus-corrida.log', 'adaptador-mqtt-corrida.log'):
    with open(os.path.join(c, n), encoding='utf-8', errors='replace') as f:
        for l in f:
            if 'no disponible' in l or 'disponible otra vez' in l:
                print(f'  {n}: {s(ns_docker(l)):.2f} s: {l.strip()[31:110]}')

# Streams: primera muestra en la meseta.
filas = [r for r in leer_csv('streams.csv') if r['stream'] == 'TELEMETRIA']
maximo = max(int(r['bytes']) for r in filas)
print(f'TELEMETRIA: máximo {maximo} B de {filas[0]["max_bytes"]}')

# Muestras de los adaptadores.
muestras = collections.defaultdict(list)
with open(os.path.join(c, 'metricas-bus.txt'), encoding='utf-8-sig') as f:
    for l in f:
        l = l.strip()
        if not l.startswith('{'): continue
        m = json.loads(l)
        comp = (m.get('etiquetas') or {}).get('componente', '')
        if m.get('medicion') == 'contadores' and comp in ('adaptador-modbus-01', 'adaptador-mqtt-01', 'nucleo'):
            muestras[comp].append((m['timestamp'], m['enteros']))
for comp in ('adaptador-modbus-01', 'adaptador-mqtt-01'):
    ms = sorted(muestras[comp])
    durante = [(t, e) for t, e in ms if t >= corte]
    base = durante[0][1]['descartadas']
    print(f'{comp}: base de descartadas {base}')
    ant = None; inicio_desc = None; lleno = None; crecimiento = []
    for t, e in durante:
        if ant and e['pendientes'] > ant[1]['pendientes'] and t <= rest:
            crecimiento.append((s(ant[0]), ant[1]['pendientes'], s(t), e['pendientes'], (e['pendientes'] - ant[1]['pendientes']) / ((t - ant[0]) / 1e9)))
        if ant and inicio_desc is None and e['descartadas'] > base:
            inicio_desc = (s(ant[0]), ant[1]['descartadas'], s(t), e['descartadas'])
        if lleno is None and e['pendientes'] >= cap: lleno = s(t)
        ant = (t, e)
    primera_pos = next((s(t) for t, e in durante if e['pendientes'] > 0), None)
    print(f'  primera muestra con pendientes > 0: {primera_pos:.1f} s; primera en la capacidad: {lleno:.1f} s')
    for a in crecimiento: print(f'  pendientes {a[1]} ({a[0]:.1f} s) -> {a[3]} ({a[2]:.1f} s): {a[4]:.1f} por s')
    print(f'  descarte empezó entre {inicio_desc[0]:.1f} s (descartadas {inicio_desc[1]}) y {inicio_desc[2]:.1f} s (descartadas {inicio_desc[3]})')
    previa = [(t, e) for t, e in ms if t < rest][-1]
    fin = ms[-1]
    print(f'  descartadas: {previa[1]["descartadas"]} en la última muestra anterior a la orden ({s(previa[0]):.1f} s), {fin[1]["descartadas"]} al final; aumento {fin[1]["descartadas"] - previa[1]["descartadas"]} después de esa muestra')

# Faltantes con timestamp posterior a la orden de restablecimiento.
pers = leer_csv('persistido.csv')
for fuente in ('modbus-01', 'mqtt-01'):
    f = [p for p in pers if p['fuente'] == fuente]
    falt = [p for p in f if p['estado'] == 'falta']
    post = [p for p in falt if int(p['timestamp']) > rest]
    corr = sum(1 for p in f if p['estado'] == 'correcta')
    print(f'{fuente}: esperadas {len(f)}, correctas {corr}, faltan {len(falt)}, faltan con timestamp posterior a la orden {len(post)}', end='')
    if post: print(f' (de {s(min(int(p["timestamp"]) for p in post)):.1f} s a {s(max(int(p["timestamp"]) for p in post)):.1f} s)')
    else: print()

# Modbus desde la red: respuestas completas y lecturas después de la orden.
regs = collections.defaultdict(list)
with open(os.path.join(c, 'registros-modbus.csv'), encoding='utf-8-sig', newline='') as fh:
    for r in csv.DictReader(fh):
        regs[(r['conexion'], r['trama'])].append(r)
completas = {k: v for k, v in regs.items() if len(v) == 40 and len({x['direccion'] for x in v}) == 40}
post_red = sum(1 for v in completas.values() if int(v[0]['captura_ns']) > rest)
corr_post = sum(1 for p in pers if p['fuente'] == 'modbus-01' and p['estado'] == 'correcta' and int(p['timestamp']) > rest)
print(f'Modbus red: {len(completas)} respuestas completas; después de la orden {post_red} respuestas = {post_red * 30} lecturas; correctas con timestamp posterior {corr_post}; diferencia {post_red * 30 - corr_post}')
cerca = sum(1 for v in completas.values() if abs(int(v[0]['captura_ns']) - rest) < 5_000_000)
print(f'  respuestas a menos de 5 ms de la orden: {cerca}')
