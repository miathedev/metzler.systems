"""FastAPI-App "metrics" — nur noch Wiring: Routen hängen an den Modulen

- config: Env-Konfiguration (POD_SELECTOR, NAMESPACE, APP_NAME)
- k8s:    K8s-Clients + collect_state() (pods + hpa + vpa + deploy)

Bewusst reduziert auf /health (Probes) und /state (Snapshot des eigenen
Namespace fuer die Live-Konsole der Startseite): kein Sampling, kein
RAM-Ringbuffer, kein SSE-Stream mehr — die Zeitreihe baut das Frontend aus
den Polls selbst auf.

OpenAPI-/Doku-Endpunkte sind deaktiviert: die API hängt öffentlich am Netz
(metzler.systems/api/metrics) und soll keine Doku exponieren.
"""

from fastapi import FastAPI
from fastapi.concurrency import run_in_threadpool
from k8s import collect_state

app = FastAPI(title="metrics", docs_url=None, redoc_url=None, openapi_url=None)


@app.get("/health")
async def api_health():
    """Liveness/Readiness — async auf dem Event-Loop (ein sync def wuerde den
    Threadpool mit den blockierenden K8s-Calls teilen), bewusst ohne
    K8s-API-Abhängigkeiten, damit der Pod auch bei ausgefallener K8s-API
    Ready bleibt."""
    return {"status": "ok"}


@app.get("/state")
async def api_state():
    """Snapshot des Namespace (pods/hpa/vpa/deploy, siehe k8s.collect_state)."""
    return await run_in_threadpool(collect_state)
