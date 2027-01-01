"""Una corrida inventada con todo lo que deja una de verdad, para probar las reglas de 004 y 005 sin Docker."""

import csv
import gzip
import json

import perf

GOEXIT = "runtime.goexit"
TRABAJO = ("runtime.memmove", "github.com/nats-io/nats-server/v2/server.(*client).parse", "github.com/nats-io/nats-server/v2/server.(*client).readLoop", GOEXIT)
AYUDA = ("runtime.scanobject", "runtime.gcDrainN", "runtime.gcAssistAlloc1", "runtime.gcAssistAlloc", "runtime.mallocgc", *TRABAJO[1:])
MARCADO = ("runtime.scanobject", "runtime.gcDrain", "runtime.gcBgMarkWorker.func2", "runtime.systemstack", "runtime.gcBgMarkWorker", GOEXIT)
HTTP = ("runtime.futex", "net/http.(*conn).serve", GOEXIT)
ARRANCO = 1000.0    # uptime del segundo 0 de la corrida; NATS arrancó 30 s antes


def escribir(carpeta, segundos=600, carga=2400, freno=None, gc_freno=0.7, gc=0.1, ocioso=0.1, limite=172, rss=lambda s: min(170, 40 + 0.6 * s), testigo=lambda s: 1000, usa=0.42, lleno=False,
             corta_en=None, actua=lambda s: s > 200, cobertura=1.0, con=True, estado="sostiene", **mas):
    """freno: (de, al) en segundos. corta_en: cuándo el generador dejó de enviar, por tener al sistema trabado. gc y gc_freno: la parte de la CPU de NATS que se lleva el recolector, afuera y adentro del freno."""
    carpeta.mkdir(parents=True, exist_ok=True)
    adentro = lambda s: bool(freno) and freno[0] <= s < freno[1]
    filas, cpu, periodos, frenados = [], 0, 0, 0
    for i in range(segundos // 5 + 1):
        s = 5.0 * i + 0.5
        filas.append({"segundo": s, "uptime": ARRANCO + s, "contenedor": "nats", "cpu_ns": cpu, "nr_periods": periodos, "nr_throttled": frenados, "throttled_time": 0, "total_rss": int(rss(s) * 2**20), "total_cache": 0, "failcnt": 0, "oom_kill": 0})
        cpu, periodos = cpu + int((0.5 if adentro(s) or lleno else usa) * 5e9), periodos + 50
        frenados += 50 if adentro(s + 2) or lleno else 2
    filas += [f | {"contenedor": c, "cpu_ns": f["cpu_ns"] // 4, "nr_throttled": 0} for f in filas for c in ("nucleo", "persistencia")]
    with (carpeta / "cgroup.csv").open("w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, filas[0])
        w.writeheader()
        w.writerows(filas)
    lineas, debe = [], 0
    for s in range(corta_en or segundos):
        sale = 0 if adentro(s) else min(carga + debe, 4 * carga)
        debe += carga - sale
        lineas.append({"segundo": s, "envios": sale, "atraso_max_ms": 1, "respuesta_p50_ms": 12 if s % 15 in (4, 5, 6) else 1})
    (carpeta / "generador.jsonl").write_text("\n".join(map(json.dumps, lineas)), encoding="utf-8")
    (carpeta / "testigo.jsonl").write_text("\n".join(json.dumps({"uptime": ARRANCO + s + 1, "us": [testigo(s)] * 5, "cpu_ns": 5_000_000 * s}) for s in range(segundos)), encoding="utf-8")
    (carpeta / "notebook.csv").write_text("segundo,cpu_total_pct\n" + "\n".join(f"{s},30" for s in range(0, segundos, 5)), encoding="utf-8")
    r = {"nombre": carpeta.name, "estado": estado, "motivos": [], "carga": carga, "segundos": segundos, "al_lado": {"acciones": []}, "generador_termino": True, "sin_observacion": [],
         "generador": {"enviados": carga * (corta_en or segundos), "previstos": carga * segundos, "causa_del_atraso": "sistema" if corta_en else ""}, "cambios": {"NATS_GOMEMLIMIT": f"{limite}MiB"}, "faltan": 0, "sobran": 0, "valor_distinto": 0,
         "latencia": {"carga-01": {"total": {"p95": 140}}},
         "contenedores": {n: {"limite_cpu": 0.5, "limite_mib": 192, "cpu_nucleos": 0.3, "sin_memoria": False, "failcnt": 0} for n in ("nats", "nucleo", "persistencia")}} | mas
    if con:
        ms, paso = [], 0.005 / usa / cobertura
        for k in range(int((segundos - 6) / paso)):
            s = 2 + k * paso
            g = gc_freno if adentro(s) else gc
            de = (k * 0.618034) % 1  # reparte parejo sin azar
            ms.append(perf.Muestra(ARRANCO + s, 5_000_000, MARCADO if de < g * 0.8 else AYUDA if de < g else TRABAJO, False))
        perf.guardar(ms, carpeta / "perf.json.gz")
        r["al_lado"] = {"acciones": [], "perf": {"proceso_desde": ARRANCO - 30}}
        texto = []
        for n in range(1, segundos):
            s, viva = n - 30, 60
            fondo = 10 * (1 - ocioso)
            texto.append(f"2027-01-01T00:00:00Z gc {n} @{n + 0.2:.3f}s 2%: 0.02+30+0.03 ms clock, 0.2+1.0/{fondo}/{10 * ocioso}+0.3 ms cpu, {85 if actua(s) else 118}->{88}->{viva} MB, {90 if actua(s) else 121} MB goal, 0 MB stacks, 0 MB globals, 12 P")
        with gzip.open(carpeta / "nats-entero.log.gz", "wt", encoding="utf-8") as f:
            f.write("[1] Starting nats-server\n" + "\n".join(texto))
    (carpeta / "resumen.json").write_text(json.dumps(r), encoding="utf-8")
    (carpeta / "energia.json").write_text('{"antes": "Online", "despues": "Online"}', encoding="utf-8")
    return r
