"""K8s-Zugriff: Client-Init und collect_pods().

collect_pods() listet die Pods des Namespace (Label-Selector POD_SELECTOR) —
ein einzelner API-Call pro Request, direkt aus dem Endpoint gerufen (kein
Cache noetig, der Pfad ist per Traefik-RateLimit gedeckelt).
"""

from datetime import UTC, datetime

from config import NAMESPACE, POD_SELECTOR, log
from kubernetes import client, config

try:
    config.load_kube_config()
except config.ConfigException:
    try:
        config.load_incluster_config()
    except config.ConfigException:
        # z.B. lokaler Lauf ohne Cluster: /health geht, /state meldet "error"
        pass

core = client.CoreV1Api()


def pod_meta(p) -> dict:
    """Metadaten + Kern-Status eines Pods. Bewusst keine Usage-Metriken —
    metrics.k8s.io wird nicht abgefragt (siehe charts/metric/templates/rbac.yaml)."""
    phase = p.status.phase or "Unknown"
    reason = p.status.reason
    for cs in p.status.container_statuses or []:
        if cs.state and cs.state.waiting:
            reason = reason or cs.state.waiting.reason
    deleting = p.metadata.deletion_timestamp is not None
    if phase in ("Succeeded", "Failed") or deleting:
        state = "leaving"
    elif phase == "Pending":
        state = "entering"
    else:
        state = "running"
    created = p.metadata.creation_timestamp
    # Bewusst ohne node/pod-ip: der Endpunkt ist oeffentlich, interne Topologie
    # (Node-Name, Pod-IP) soll nicht preisgegeben werden.
    return {
        "uid": p.metadata.uid,
        "name": p.metadata.name,
        "namespace": p.metadata.namespace,
        "labels": p.metadata.labels or {},
        "created": created.isoformat() if created else None,
        "phase": phase,
        "reason": reason,
        "state": state,
    }


def collect_pods() -> dict:
    """Snapshot der Pods (Label-Selector POD_SELECTOR), nach Alter sortiert.

    Fehler am K8s-Call werden geloggt und als "error"-Feld geliefert, nie als
    500 — keine internen Fehlerdetails oeffentlich ausliefern (der Endpoint
    haengt am Netz), Details stehen im Pod-Log."""
    out: dict = {"time": datetime.now(UTC).isoformat(), "pods": []}
    try:
        pods = core.list_namespaced_pod(
            NAMESPACE, label_selector=POD_SELECTOR).items
        pods.sort(key=lambda p: p.metadata.creation_timestamp
                  or datetime.min.replace(tzinfo=UTC))
        out["pods"] = [pod_meta(p) for p in pods]
    except Exception as e:  # noqa: BLE001 - K8s-Client wirft ApiException, URLError, ...
        log(f"pod collection failed: {e}")
        out["error"] = "pod collection failed"
    return out
