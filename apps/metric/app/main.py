"""FastAPI-App "metrics" — nur noch Wiring: Routen hängen an den Modulen

- config: Env-Konfiguration (POD_SELECTOR, NAMESPACE)
- k8s:    K8s-Client + collect_pods()

Bewusst reduziert auf /health (Probes) und /state (Metadaten der website-
Pods): kein Sampling, kein RAM-Ringbuffer, kein SSE-Stream mehr.

OpenAPI-/Doku-Endpunkte sind deaktiviert: die API hängt öffentlich am Netz
(metzler.systems/api/metrics) und soll keine Doku exponieren.
"""

from fastapi import FastAPI
from fastapi.concurrency import run_in_threadpool
from k8s import collect_pods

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
    """Snapshot der website-Pods (Metadaten, siehe k8s.collect_pods)."""
    return await run_in_threadpool(collect_pods)
