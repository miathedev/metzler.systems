"""K8s-Zugriff: Client-Init und die Collector-Funktionen fuer /state.

collect_state() liefert einen Snapshot des eigenen Namespace (siehe config):
- pods (Label-Selector POD_SELECTOR) inkl. requests des Containers — Basis fuer
  die VPA-Anzeige (requests vs. Empfehlung)
- HPA des Apps (autoscaling/v2): min/max/current/desired + Utilization vs. Target
- VPA des Apps (autoscaling.k8s.io/v1, CustomObject): updateMode, maxAllowed,
  Empfehlung (target/upper/lower)
- Deployment des Apps: Default-requests/limits aus dem Template als
  Vergleichsbasis "Default vs. VPA-Empfehlung"

Kein metrics.k8s.io: die Utilization kommt direkt aus dem HPA-Status
(averageUtilization gegen requests gerechnet) — so spart sich die App das
RBAC auf die Metrics-API. Jeder Collector fängt seine Fehler selbst und meldet
sie als generisches "error"-Feld, nie als 500 und nie mit internen Details.
"""

from datetime import UTC, datetime

from config import APP_NAME, NAMESPACE, POD_SELECTOR, log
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
apps_api = client.AppsV1Api()
autoscaling = client.AutoscalingV2Api()
custom = client.CustomObjectsApi()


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
    # requests/limits des ersten Containers: die website hat genau einen
    # Container (Chart), die Roh-Strings ("25m", "128Mi") parst das Frontend.
    # Damit sieht man auf der Seite, welche requests der VPA (updateMode
    # Initial) den Pods beim Start mitgegeben hat.
    containers = getattr(p.spec, "containers", None) or []
    resources = containers[0].resources if containers else None
    requests = (resources.requests if resources else None) or {}
    limits = (resources.limits if resources else None) or {}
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
        "requests": {"cpu": requests.get("cpu"), "memory": requests.get("memory")},
        "limits": {"cpu": limits.get("cpu"), "memory": limits.get("memory")},
    }


def collect_pods() -> dict:
    """Snapshot der Pods (Label-Selector POD_SELECTOR), nach Alter sortiert.

    Fehler am K8s-Call werden geloggt und als "error"-Feld geliefert, nie als
    500 — keine internen Fehlerdetails oeffentlich ausliefern (der Endpoint
    haengt am Netz), Details stehen im Pod-Log."""
    out: dict = {"time": datetime.now(UTC).isoformat(), "pods": []}
    try:
        pods = core.list_namespaced_pod(NAMESPACE, label_selector=POD_SELECTOR).items
        pods.sort(
            key=lambda p: (
                p.metadata.creation_timestamp or datetime.min.replace(tzinfo=UTC)
            )
        )
        out["pods"] = [pod_meta(p) for p in pods]
    except Exception as e:  # noqa: BLE001 - K8s-Client wirft ApiException, URLError, ...
        log(f"pod collection failed: {e}")
        out["error"] = "pod collection failed"
    return out


def _resource_metrics(metrics) -> tuple[dict, dict]:
    """HPA spec.metrics/status.currentMetrics -> (targets, current) je Ressource.

    targets: {"cpu": 80} (averageUtilization), current: {"cpu": {"utilization":
    45, "value": "12m"}}. Nur type=Resource wird ausgewertet (POD/External
    spielen hier keine Rolle).
    """
    targets: dict = {}
    current: dict = {}
    for m in metrics or []:
        if getattr(m, "type", None) != "Resource" or not m.resource:
            continue
        name = m.resource.name
        target = getattr(m.resource, "target", None)
        if target is not None:
            targets[name] = getattr(target, "average_utilization", None)
        cur = getattr(m.resource, "current", None)
        if cur is not None:
            current[name] = {
                "utilization": cur.average_utilization,
                "value": cur.average_value,
            }
    return targets, current


def collect_hpa() -> dict:
    """HPA des Apps (autoscaling/v2): Replicas aktuell/desired, min/max und
    Utilization vs. Target — das ist, was der HPA-Controller gemeldet hat.

    Bei mehreren HPAs im Namespace gewinnt der mit scaleTargetRef.name ==
    APP_NAME, sonst der erste. Fehler landen als "error"-Feld (siehe collect_state).
    """
    try:
        hpas = autoscaling.list_namespaced_horizontal_pod_autoscaler(NAMESPACE).items
        hpa = next(
            (h for h in hpas if h.spec.scale_target_ref.name == APP_NAME),
            hpas[0] if hpas else None,
        )
        if hpa is None:
            return {"error": "no hpa found"}
        spec, st = hpa.spec, hpa.status
        # spec.metrics traegt target, status.currentMetrics current — der
        # Helper liest beides, jeweils nur das vorhandene Feld landet im Dict
        targets, _ = _resource_metrics(spec.metrics)
        _, current = _resource_metrics(st.current_metrics)
        # status.conditions[].message bewusst NICHT im Payload: Controller-
        # Meldungen koennen interne Details enthalten (z.B. Metrics-API-Fehler)
        # und der Endpunkt ist oeffentlich — siehe Modul-Docstring.
        return {
            "name": hpa.metadata.name,
            "min": spec.min_replicas,
            "max": spec.max_replicas,
            "current": st.current_replicas,
            "desired": st.desired_replicas,
            "targets": targets,
            "currentMetrics": current,
        }
    except Exception as e:  # noqa: BLE001
        log(f"hpa collection failed: {e}")
        return {"error": "hpa collection failed"}


def collect_vpa() -> dict:
    """VPA des Apps (autoscaling.k8s.io/v1 via CustomObjectsApi, da die CRD
    nicht im Standard-Client ist): updateMode, maxAllowed und die Empfehlung
    (target/upperBound/lowerBound) aus status.recommendation.

    Roh-Strings ("250m", "200Mi") — das Frontend parst und rechnet.
    """
    try:
        vpas = custom.list_namespaced_custom_object(
            "autoscaling.k8s.io",
            "v1",
            NAMESPACE,
            "verticalpodautoscalers",
        ).get("items", [])
        vpa = next(
            (v for v in vpas if v.get("metadata", {}).get("name") == APP_NAME),
            vpas[0] if vpas else None,
        )
        if vpa is None:
            return {"error": "no vpa found"}
        spec, status = vpa.get("spec", {}), vpa.get("status", {})
        policies = (spec.get("resourcePolicy") or {}).get("containerPolicies") or [{}]
        recs = (status.get("recommendation") or {}).get("containerRecommendations") or [
            {}
        ]
        rec = recs[0] or {}
        return {
            "name": vpa["metadata"]["name"],
            "updateMode": (spec.get("updatePolicy") or {}).get("updateMode"),
            "maxAllowed": policies[0].get("maxAllowed") or {},
            "target": rec.get("target") or {},
            "upper": rec.get("upperBound") or {},
            "lower": rec.get("lowerBound") or {},
        }
    except Exception as e:  # noqa: BLE001
        log(f"vpa collection failed: {e}")
        return {"error": "vpa collection failed"}


def collect_deploy() -> dict:
    """Deployment des Apps: Default-requests/limits aus dem Pod-Template als
    Vergleichsbasis (was das Chart vorsieht, bevor der VPA greift) + replicas
    aus der spec (was der HPA gerade kommandiert)."""
    try:
        dep = apps_api.read_namespaced_deployment(APP_NAME, NAMESPACE)
        cont = dep.spec.template.spec.containers[0]
        res = cont.resources
        requests = (res.requests if res else None) or {}
        limits = (res.limits if res else None) or {}
        return {
            "name": dep.metadata.name,
            "replicas": dep.spec.replicas,
            "requests": {"cpu": requests.get("cpu"), "memory": requests.get("memory")},
            "limits": {"cpu": limits.get("cpu"), "memory": limits.get("memory")},
        }
    except Exception as e:  # noqa: BLE001
        log(f"deploy collection failed: {e}")
        return {"error": "deploy collection failed"}


def collect_state() -> dict:
    """Ein Snapshot fuer /state: pods + hpa + vpa + deploy. Die Sektionen
    fallen einzeln aus (jeweils eigenes "error"-Feld), der Rest bleibt
    brauchbar — z.B. wenn das VPA-CRD (noch) nicht im Cluster ist."""
    out = collect_pods()
    out["hpa"] = collect_hpa()
    out["vpa"] = collect_vpa()
    out["deploy"] = collect_deploy()
    return out
