# A13, paso 4: recursos y latencia durante el corte y la recuperación, leídos
# solo de los archivos guardados de las cinco corridas de A12 (sin levantar
# servicios). Escribe en esta carpeta, sin sobrescribir:
#   recursos-tomas.csv       una fila por toma de docker stats y corrida, con
#                            su fase y si tiene datos de los seis componentes
#   recursos-fases.csv       por corrida, fase y componente: tomas, CPU y
#                            memoria (media y máxima), más el conjunto
#   latencia-ventanas.csv    una fila por período de la persistencia y fuente,
#                            con su fase y su clase
#   latencia-fases.csv       por corrida, fase y fuente: clases, eventos,
#                            media ponderada, máximo y p95 por ventana
#   lectura-a12.txt          el resumen
#
# Fuentes, por corrida (docs/validation/resilience-tests/<corrida>/):
#   corte.csv (orden del corte), hitos.csv (orden de restablecimiento y cruce
#   del piso), vaciado-adaptadores.csv (vaciado de los buffers),
#   linea-de-tiempo.csv (simuladores arrancados y detenidos), recursos.csv
#   (docker stats) y metricas-bus.txt (captura de metricas.> en el bus; en las
#   cinco corridas coincide con InfluxDB: metricas-corte.txt).
#
# Relojes: los instantes de la orden del corte, del restablecimiento y de las
# tomas de docker stats son de la estación; los timestamps de las muestras de
# métricas, de Docker. La diferencia entre los dos relojes se acotó solo en el
# escenario 3 de A12 (entre -0,50 y +0,40 s alrededor del restablecimiento);
# en las otras corridas no se midió.
#
# Rótulos: una ventana de latencia (q, p] que se superpone con la recuperación
# se informa como "superpuesta con la recuperación", y sus conteos y p95 son
# los de la ventana completa, que puede empezar antes de la orden de
# restablecimiento o terminar después del fin de la recuperación. Una toma de
# docker stats se ubica por su hora de pedido: "pedida durante la
# recuperación".
#
#   python -X utf8 leer-a12.py
import csv, json, os, statistics
from datetime import datetime

AQUI = os.path.dirname(os.path.abspath(__file__))
A12 = os.path.normpath(os.path.join(AQUI, '..', '..', 'resilience-tests'))
CORRIDAS = [
    ('escenario 1, corte de 60 min', '2026-12-01_192611-escenario1-stop-60min'),
    ('escenario 2, pausa 1', '2026-12-01_215826-escenario2-pausa-10min-corrida-1'),
    ('escenario 2, pausa 2', '2026-12-01_222448-escenario2-pausa-10min-corrida-2'),
    ('escenario 2, pausa 3', '2026-12-01_225100-escenario2-pausa-10min-corrida-3'),
    ('escenario 3, saturación', '2026-12-02_025511-escenario3-saturacion-4mib-buffer3600-600s'),
]
SEIS = ['nats', 'influxdb', 'adaptador-modbus', 'adaptador-mqtt', 'nucleo', 'persistencia']
FUENTES = ['modbus-01', 'mqtt-01']
FASES = ['antes', 'cruza la orden del corte', 'corte', 'recuperación', 'después']
# Rótulo de la fase de recuperación en cada salida.
ROT_VENTANA = {'recuperación': 'superpuesta con la recuperación'}
ROT_TOMA = {'recuperación': 'pedida durante la recuperación'}
HUECO = 15e9
MIB = 1024 * 1024


def salida(nombre):
    ruta = os.path.join(AQUI, nombre)
    if os.path.exists(ruta):
        raise SystemExit(f'{ruta} ya existe y no se sobrescribe')
    return ruta


def ns(hora):  # hora de la estación con zona, a ns Unix
    return int(datetime.fromisoformat(hora).timestamp() * 1000) * 1000000


def hora(n):
    return datetime.fromtimestamp(n / 1e9).astimezone().isoformat(timespec='milliseconds')


def leer_csv(c, nombre):
    with open(os.path.join(A12, c, nombre), encoding='utf-8-sig', newline='') as f:
        return list(csv.DictReader(f))


def una(filas, col, valor, campo):
    f = [x for x in filas if x[col] == valor]
    if len(f) != 1:
        raise SystemExit(f'se esperaba una fila con {col}={valor} y hay {len(f)}')
    return f[0][campo]


def fase(q, p, m):
    """Fase de un intervalo (q, p] en ns, con los instantes m de la corrida."""
    if p <= m['corte']:
        return 'antes'
    if q < m['corte']:
        return 'cruza la orden del corte'
    if p <= m['rest']:
        return 'corte'
    if q < m['fin_rec']:
        return 'recuperación'
    return 'después'


def r(x, d=3):
    return '' if x is None else f'{x:.{d}f}'


tomas_csv, fases_rec, ventanas_csv, fases_lat, texto = [], [], [], [], []
for nombre, c in CORRIDAS:
    corte = leer_csv(c, 'corte.csv')
    hitos = leer_csv(c, 'hitos.csv')
    linea = leer_csv(c, 'linea-de-tiempo.csv')
    vaciado = leer_csv(c, 'vaciado-adaptadores.csv')
    m = {'corte': int(una(corte, 'paso', 'Orden del corte', 'instante_ns'))}
    m['rest'] = ns(una(hitos, 'hito', 'Orden de restablecimiento', 'instante'))
    m['cruce'] = ns(una(hitos, 'hito', 'El consumidor alcanzó la secuencia objetivo', 'instante'))
    # Fin de la recuperación: el cruce del piso (fin de la primera lectura que
    # alcanza el objetivo) o, si los buffers de los adaptadores tenían
    # pendientes al restablecer, su primera muestra en 0, lo que ocurra último.
    vac = [ns(v['primera_en_0_desde_el_restablecimiento']) for v in vaciado if v['resultado'].startswith('vació')]
    m['fin_rec'] = max([m['cruce']] + vac)
    arr = [ns(x['hora']) for x in linea if x['evento'] == 'Simuladores arrancados']
    det = [ns(x['hora']) for x in linea if x['evento'] == 'Simuladores detenidos']
    m['activas'] = (arr[0], det[-1])
    texto.append(f'== {nombre} ({c})')
    texto.append(f'  orden del corte {hora(m["corte"])}; orden de restablecimiento {hora(m["rest"])}; '
                 f'cruce del piso {hora(m["cruce"])} (+{(m["cruce"] - m["rest"]) / 1e9:.3f} s); '
                 f'fin de la recuperación {hora(m["fin_rec"])} (+{(m["fin_rec"] - m["rest"]) / 1e9:.3f} s'
                 f'{", vaciado de los adaptadores" if m["fin_rec"] > m["cruce"] else ""})')

    # ----- Recursos (docker stats). Cada toma se ubica por su hora de pedido
    # (recursos.csv de A12 no tiene hora_fin).
    porhora = {}
    for f in leer_csv(c, 'recursos.csv'):
        porhora.setdefault(f['hora'], []).append(f)
    horas = sorted(porhora, key=ns)
    tomas = []
    for h in horas:
        t = ns(h)
        if not (m['activas'][0] <= t <= m['activas'][1]):
            continue
        d = {f['servicio']: f for f in porhora[h]}
        estados = {s: (d[s]['estado'] if s in d else 'ausente') for s in SEIS + ['grafana']}
        # Datos de los seis: los seis presentes, con memoria mayor que 0. Un
        # contenedor en pausa conserva su memoria y docker stats la informa.
        completa = all(s in d and d[s]['estado'] in ('running', 'paused') and d[s]['memoria_bytes'] not in ('', '0') for s in SEIS)
        f_ = fase(t, t, m)
        tomas.append((t, f_, d, completa, h))
        tomas_csv.append({'corrida': nombre, 'hora_de_pedido': h, 'fase': ROT_TOMA.get(f_, f_), 'datos_de_los_seis': 'si' if completa else 'no',
                          'estado_influxdb': estados['influxdb'],
                          'memoria_seis_mib': r(sum(int(d[s]['memoria_bytes']) for s in SEIS) / MIB, 1) if completa else '',
                          'cpu_seis_nucleos': r(sum(float(d[s]['cpu_pct_100_es_un_nucleo']) for s in SEIS) / 100, 4) if completa else ''})
    sep = [(tomas[i][0] - tomas[i - 1][0]) / 1e9 for i in range(1, len(tomas))]
    texto.append(f'  docker stats con las fuentes activas: {len(tomas)} tomas, separación media {statistics.mean(sep):.1f} s, '
                 f'mínima {min(sep):.1f} s y máxima {max(sep):.1f} s (10 s pedidos más lo que tarda la toma)')
    dentro = [t for t in tomas if m['rest'] <= t[0] <= m['fin_rec']]
    antes_ = [t for t in tomas if t[0] < m['rest']]
    despues_ = [t for t in tomas if t[0] > m['fin_rec']]
    dur = (m['fin_rec'] - m['rest']) / 1e9
    if dentro:
        texto.append(f'  recuperación ({dur:.3f} s): {len(dentro)} tomas pedidas dentro: ' + ', '.join(f'{hora(t[0])} (+{(t[0] - m["rest"]) / 1e9:.1f} s)' for t in dentro))
    else:
        texto.append(f'  recuperación ({dur:.3f} s): ninguna toma pedida dentro. La última pedida antes, {hora(antes_[-1][0])} '
                     f'({(antes_[-1][0] - m["rest"]) / 1e9:+.1f} s), y la primera pedida después, {hora(despues_[0][0])} '
                     f'({(despues_[0][0] - m["rest"]) / 1e9:+.1f} s)')
    for f_ in FASES:
        ts = [t for t in tomas if t[1] == f_]
        if not ts:
            continue
        comp = [t for t in ts if t[3]]
        fila = {'corrida': nombre, 'fase': ROT_TOMA.get(f_, f_), 'componente': 'seis (tomas completas)', 'tomas': len(comp), 'tomas_en_la_fase': len(ts)}
        if comp:
            mem = [sum(int(t[2][s]['memoria_bytes']) for s in SEIS) / MIB for t in comp]
            cpu = [sum(float(t[2][s]['cpu_pct_100_es_un_nucleo']) for s in SEIS) / 100 for t in comp]
            im, ic = mem.index(max(mem)), cpu.index(max(cpu))
            fila.update({'cpu_media_nucleos': r(statistics.mean(cpu), 4), 'cpu_max_nucleos': r(max(cpu), 4),
                         'cpu_max_hora_de_pedido': comp[ic][4],
                         'memoria_media_mib': r(statistics.mean(mem), 1), 'memoria_max_mib': r(max(mem), 1),
                         'memoria_max_hora_de_pedido': comp[im][4],
                         'memoria_max_desde_la_orden_de_restablecimiento_s': f'{(comp[im][0] - m["rest"]) / 1e9:+.1f}'})
            texto.append(f'  pico conjunto de memoria, fase {ROT_TOMA.get(f_, f_)}: {max(mem):.1f} MiB en la toma pedida a las {comp[im][4]} '
                         f'({(comp[im][0] - m["rest"]) / 1e9:+.1f} s desde la orden de restablecimiento), {len(comp)} tomas completas de {len(ts)}')
        else:
            texto.append(f'  pico conjunto de memoria, fase {ROT_TOMA.get(f_, f_)}: sin tomas con datos de los seis ({len(ts)} tomas)')
        fases_rec.append(fila)
        for s in SEIS + ['grafana']:
            v = [t[2][s] for t in ts if s in t[2] and t[2][s]['estado'] in ('running', 'paused')]
            fila = {'corrida': nombre, 'fase': ROT_TOMA.get(f_, f_), 'componente': s, 'tomas': len(v), 'tomas_en_la_fase': len(ts)}
            if v:
                cpu = [float(x['cpu_pct_100_es_un_nucleo']) / 100 for x in v]
                mem = [int(x['memoria_bytes']) / MIB for x in v]
                fila.update({'cpu_media_nucleos': r(statistics.mean(cpu), 4), 'cpu_max_nucleos': r(max(cpu), 4),
                             'memoria_media_mib': r(statistics.mean(mem), 1), 'memoria_max_mib': r(max(mem), 1),
                             'estados': ','.join(sorted({x['estado'] for x in v}))})
            fases_rec.append(fila)

    # ----- Latencia: la persistencia resume cada 10 s lo que confirmó desde
    # su toma anterior; la muestra con timestamp p cubre (q, p]. Las tomas y
    # los escritos salen de los contadores de la persistencia (stream
    # telemetria), que comparten timestamp con la latencia.
    cont, lat = {}, {}
    with open(os.path.join(A12, c, 'metricas-bus.txt'), encoding='utf-8-sig') as f:
        for l in f:
            if not l.strip():
                continue
            o = json.loads(l)
            if o['medicion'] == 'contadores' and o['etiquetas'].get('componente') == 'persistencia' and o['etiquetas'].get('stream') == 'telemetria':
                cont[o['timestamp']] = o['enteros']
            elif o['medicion'] == 'latencia':
                lat[(o['etiquetas']['fuente'], o['timestamp'])] = o['enteros']
    ps = sorted(cont)
    for i in range(1, len(ps)):
        q, p = ps[i - 1], ps[i]
        if not (m['activas'][0] < p <= m['activas'][1] + 60e9):
            continue
        a, b = cont[q], cont[p]
        f_ = fase(q, p, m)
        sin_evid = ''
        if p - q > HUECO:
            sin_evid = f'tomas separadas por {(p - q) / 1e9:.1f} s'
        elif a['arranque'] != b['arranque']:
            sin_evid = 'la persistencia se reinició'
        esc = b['escritos'] - a['escritos']
        fall = b['escrituras_fallidas'] - a['escrituras_fallidas']
        for fu in FUENTES:
            o = lat.get((fu, p))
            v = {'corrida': nombre, 'fuente': fu, 'desde': hora(q), 'hasta': hora(p), 'fase': ROT_VENTANA.get(f_, f_),
                 'escritos_telemetria': esc, 'escrituras_fallidas': fall, 'eventos': '', 'excluidas': '',
                 'media_ms': '', 'p95_ms': '', 'max_ms': ''}
            if sin_evid:
                v['clase'] = f'sin evidencia ({sin_evid})'
            elif o and o['eventos'] > 0:
                v.update({'clase': 'escrituras observadas', 'eventos': o['eventos'], 'excluidas': o['excluidas'],
                          'media_ms': r(o['media_ns'] / 1e6), 'p95_ms': r(o['p95_ns'] / 1e6), 'max_ms': r(o['max_ns'] / 1e6)})
            elif o:
                v.update({'clase': 'solo excluidas', 'eventos': 0, 'excluidas': o['excluidas']})
            elif esc == 0:
                v['clase'] = 'sin escrituras observadas'
            else:
                v['clase'] = 'sin muestra de la fuente'
            ventanas_csv.append(v)

    vs_corrida = [v for v in ventanas_csv if v['corrida'] == nombre]
    for f_ in FASES:
        for fu in FUENTES:
            vs = [v for v in vs_corrida if v['fase'] == ROT_VENTANA.get(f_, f_) and v['fuente'] == fu]
            if not vs:
                continue
            obs = [v for v in vs if v['clase'] == 'escrituras observadas']
            fila = {'corrida': nombre, 'fase': ROT_VENTANA.get(f_, f_), 'fuente': fu, 'ventanas': len(vs)}
            for cl in ('escrituras observadas', 'solo excluidas', 'sin escrituras observadas', 'sin muestra de la fuente'):
                fila[cl] = sum(1 for v in vs if v['clase'] == cl)
            fila['sin evidencia'] = sum(1 for v in vs if v['clase'].startswith('sin evidencia'))
            if obs:
                ev = sum(v['eventos'] for v in obs)
                p95 = [float(v['p95_ms']) for v in obs]
                fila.update({'eventos': ev,
                             'media_ponderada_ms': r(sum(float(v['media_ms']) * v['eventos'] for v in obs) / ev),
                             'max_ms': r(max(float(v['max_ms']) for v in obs)),
                             'p95_por_ventana_min_ms': r(min(p95)), 'p95_por_ventana_mediana_ms': r(statistics.median(p95)),
                             'p95_por_ventana_max_ms': r(max(p95))})
            fases_lat.append(fila)
    texto.append('  latencia por fase (ventana en que la persistencia registró la escritura exitosa; conteos y p95 de la ventana completa):')
    for fila in [x for x in fases_lat if x['corrida'] == nombre]:
        t = (f'    {fila["fase"]}, {fila["fuente"]}: {fila["ventanas"]} ventanas (observadas {fila["escrituras observadas"]}, '
             f'sin escrituras observadas {fila["sin escrituras observadas"]}, sin muestra de la fuente {fila["sin muestra de la fuente"]}, '
             f'solo excluidas {fila["solo excluidas"]}, sin evidencia {fila["sin evidencia"]})')
        if 'eventos' in fila:
            t += (f'; {fila["eventos"]} eventos, media {fila["media_ponderada_ms"]} ms, máx. {fila["max_ms"]} ms, '
                  f'p95 por ventana {fila["p95_por_ventana_min_ms"]} / {fila["p95_por_ventana_mediana_ms"]} / {fila["p95_por_ventana_max_ms"]} ms')
        texto.append(t)
    texto.append('  ventanas que se superponen con la recuperación (conteos y p95 de la ventana completa):')
    for v in [x for x in vs_corrida if x['fase'] == ROT_VENTANA['recuperación']]:
        texto.append(f'    {v["fuente"]} {v["desde"][11:23]} a {v["hasta"][11:23]}: {v["clase"]}, escritos {v["escritos_telemetria"]}, '
                     f'eventos {v["eventos"]}, media {v["media_ms"]} ms, p95 {v["p95_ms"]} ms, máx. {v["max_ms"]} ms')


def escribir(nombre, filas):
    campos = []
    for f in filas:
        for k in f:
            if k not in campos:
                campos.append(k)
    with open(salida(nombre), 'w', encoding='utf-8-sig', newline='') as f:
        w = csv.DictWriter(f, fieldnames=campos)
        w.writeheader()
        w.writerows(filas)


escribir('recursos-tomas.csv', tomas_csv)
escribir('recursos-fases.csv', fases_rec)
escribir('latencia-ventanas.csv', ventanas_csv)
escribir('latencia-fases.csv', fases_lat)
with open(salida('lectura-a12.txt'), 'w', encoding='utf-8') as f:
    f.write('\n'.join(texto) + '\n')
print('\n'.join(texto))
