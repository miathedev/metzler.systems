"""Zentrale Konfiguration: Env-Variablen + Logging."""

import os
from datetime import UTC, datetime

# Nur diesen Namespace auslesen. Im Deployment via Downward-API injiziert
# (POD_NAMESPACE, siehe charts/metric/templates/deployment.yaml) — ein
# hartkodierter Wert wuerde in einem anderen Release-Namespace falsch liegen.
NAMESPACE = os.environ.get("POD_NAMESPACE", "") or "website"

# Nur diese Pods ausliefern (Label-Selector, leer = alle). Default: nur die
# website — load/metric sind Infrastruktur, keine Show-Content.
POD_SELECTOR = (
    os.environ.get("METRIC_POD_SELECTOR", "") or "app.kubernetes.io/name=website"
)


# App-Name fuer HPA/VPA/Deployment-Lookup: aus dem Label-Selector gezogen
# (app.kubernetes.io/name=website -> "website"), damit ein umbenanntes Release
# nicht an einem hartkodierten Namen haengt.
def _app_name() -> str:
    for part in POD_SELECTOR.split(","):
        if "=" in part:
            key, value = part.split("=", 1)
            if key.strip() == "app.kubernetes.io/name" and value.strip():
                return value.strip()
    return "website"


APP_NAME = _app_name()


def log(msg: str) -> None:
    print(f"[{datetime.now(UTC).isoformat()}] {msg}", flush=True)
