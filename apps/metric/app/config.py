"""Zentrale Konfiguration: Env-Variablen + Logging."""

import os
from datetime import UTC, datetime

# Nur diesen Namespace auslesen. Im Deployment via Downward-API injiziert
# (POD_NAMESPACE, siehe charts/metric/templates/deployment.yaml) — ein
# hartkodierter Wert wuerde in einem anderen Release-Namespace falsch liegen.
NAMESPACE = os.environ.get("POD_NAMESPACE", "") or "website"

# Nur diese Pods ausliefern (Label-Selector, leer = alle). Default: nur die
# website — load/metric sind Infrastruktur, keine Show-Content.
POD_SELECTOR = os.environ.get("METRIC_POD_SELECTOR", "") \
    or "app.kubernetes.io/name=website"


def log(msg: str) -> None:
    print(f"[{datetime.now(UTC).isoformat()}] {msg}", flush=True)
