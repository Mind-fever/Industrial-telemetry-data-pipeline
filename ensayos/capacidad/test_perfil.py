"""El reparto del perfil, con pilas como las que escribe go tool pprof."""

import pytest

import perfil

R = "github.com/Mind-fever/Industrial-telemetry-data-pipeline/"


@pytest.mark.parametrize("pila,esperado", [
    (["runtime.scanobject", "runtime.gcDrain", "runtime.gcBgMarkWorker"], "recolector"),
    # Al pedir memoria se puede ayudar al recolector: es costo del recolector, aunque lo pague el pedido.
    (["runtime.greyobject", "runtime.gcAssistAlloc", "runtime.mallocgc", "encoding/json.Marshal", "net/http.(*conn).serve"], "recolector"),
    (["runtime.mallocgc", "encoding/json.(*Decoder).Decode", "main.decodificar", "main.(*servidor).recibir", "net/http.(*conn).serve"], "json_y_transformacion"),
    (["runtime.mapaccess2_faststr", "main.mapeos.transformar", "main.(*servidor).recibir"], "json_y_transformacion"),
    (["encoding/json.Marshal", "main.(*publicadorJetStream).publicar", "main.(*servidor).recibir"], "json_y_transformacion"),
    (["runtime.selectgo", "main.(*publicadorJetStream).publicar", "main.(*servidor).recibir"], "nats"),
    # El JSON del PubAck lo lee nats.go: es parte de publicar.
    (["encoding/json.Unmarshal", "github.com/nats-io/nats.go/jetstream.(*jetStream).PublishMsg", "main.(*publicadorJetStream).publicar"], "nats"),
    (["internal/runtime/syscall/linux.Syscall6", "syscall.write", "net.(*conn).Write", "github.com/nats-io/nats.go.(*Conn).flusher"], "nats"),
    (["internal/runtime/syscall/linux.Syscall6", "syscall.write", "net.(*conn).Write", "net/http.checkConnErrorWriter.Write", "net/http.(*conn).serve"], "http"),
    (["github.com/nats-io/nats.go.(*Conn).publish", R + "internal/metricas.(*Publicador).ciclo"], "metricas_y_log"),
    (["syscall.write", "os.(*File).Write", "log.(*Logger).output", "log.Printf", "main.(*servidor).noDisponible"], "metricas_y_log"),
    (["runtime.futex", "runtime.futexsleep", "runtime.stopm", "runtime.findRunnable", "runtime.schedule", "runtime.park_m", "runtime.mcall"], "planificador"),
    # Despertar un hilo desde una petición es costo de esa petición.
    (["runtime.futex", "runtime.futexwakeup", "runtime.ready", "net/http.(*connReader).backgroundRead"], "http"),
    (["runtime.futex", "runtime.futexwakeup", "_.goready.func1", "runtime.systemstack"], "planificador"),
    (["time.now", "main.main"], "otros"),
])
def test_grupo(pila, esperado):
    assert perfil.grupo(pila) == esperado


TRAZAS = """File: componente
Type: cpu
Duration: 2s, Total samples = 1000000us (50.00%)
-----------+-------------------------------------------------------
  600000us   internal/runtime/syscall/linux.Syscall6
             net.(*conn).Write
             net/http.(*conn).serve
-----------+-------------------------------------------------------
      bytes:  4kB
  300000us   strconv.ParseFloat (inline)
             encoding/json.(*Decoder).Decode
             main.decodificar
             main.(*servidor).recibir
             net/http.(*conn).serve
-----------+-------------------------------------------------------
  100000us   runtime.futex
             runtime.findRunnable
             runtime.mcall
-----------+-------------------------------------------------------
"""


def test_resumen():
    x = perfil.resumir(perfil.leer(TRAZAS))
    assert (x["segundos"], x["cpu_nucleos"]) == (2, 0.5)
    assert x["grupos"]["http"] == {"nucleos": 0.3, "parte": 0.6, "en_el_sistema": 0.6}
    assert x["grupos"]["json_y_transformacion"] == {"nucleos": 0.15, "parte": 0.3, "en_el_sistema": 0.0}
    assert x["grupos"]["planificador"]["en_el_sistema"] == 0.1
    assert sum(g["parte"] for g in x["grupos"].values()) == pytest.approx(1)
    assert x["propias"] == {"main.decodificar": 0.3, "main.(*servidor).recibir": 0.3}
    assert x["funciones"]["strconv.ParseFloat"] == 0.3


def test_no_se_pierde_ninguna_muestra():
    with pytest.raises(ValueError, match="suman"):
        perfil.resumir(perfil.leer(TRAZAS.replace("1000000us", "1200000us")))
    with pytest.raises(ValueError):
        perfil.leer("otra cosa")
