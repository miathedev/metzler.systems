"""test_k8s.py — pod_meta()/collect_pods() aus app/k8s.py mit Fake-Pods
(SimpleNamespace), ohne Cluster."""

from datetime import datetime
from types import SimpleNamespace

import k8s

_UNSET = object()


def _pod(
    name="website-abc",
    phase="Running",
    reason=None,
    waiting=None,
    deleting=False,
    created="2026-11-21T12:00:00+00:00",
    labels=_UNSET,
):
    ts = datetime.fromisoformat(created) if created else None
    return SimpleNamespace(
        metadata=SimpleNamespace(
            uid=f"uid-{name}",
            name=name,
            namespace="website",
            labels={"app.kubernetes.io/name": "website"}
            if labels is _UNSET
            else labels,
            creation_timestamp=ts,
            deletion_timestamp=ts if deleting else None,
        ),
        spec=SimpleNamespace(
            node_name="node-1",
            containers=[
                SimpleNamespace(
                    resources=SimpleNamespace(
                        requests={"cpu": "25m", "memory": "128Mi"},
                        limits={"cpu": "25m", "memory": "128Mi"},
                    )
                )
            ],
        ),
        status=SimpleNamespace(
            phase=phase,
            reason=reason,
            pod_ip="127.0.0.1",
            container_statuses=[
                SimpleNamespace(state=SimpleNamespace(waiting=waiting)),
            ]
            if waiting
            else [],
        ),
    )


def _hpa(name="website", target="website", min_r=2, max_r=10, current=2, desired=3):
    return SimpleNamespace(
        metadata=SimpleNamespace(name=name),
        spec=SimpleNamespace(
            scale_target_ref=SimpleNamespace(name=target),
            min_replicas=min_r,
            max_replicas=max_r,
            metrics=[
                SimpleNamespace(
                    type="Resource",
                    resource=SimpleNamespace(
                        name="cpu",
                        target=SimpleNamespace(average_utilization=80),
                        current=None,
                    ),
                ),
                SimpleNamespace(
                    type="Resource",
                    resource=SimpleNamespace(
                        name="memory",
                        target=SimpleNamespace(average_utilization=80),
                        current=None,
                    ),
                ),
            ],
        ),
        status=SimpleNamespace(
            current_replicas=current,
            desired_replicas=desired,
            current_metrics=[
                SimpleNamespace(
                    type="Resource",
                    resource=SimpleNamespace(
                        name="cpu",
                        target=None,
                        current=SimpleNamespace(
                            average_utilization=45, average_value="12m"
                        ),
                    ),
                ),
            ],
            conditions=[
                SimpleNamespace(
                    type="ScalingActive",
                    message="the HPA was able to calculate a replica count",
                )
            ],
        ),
    )


def _vpa_dict(name="website", mode="Initial"):
    return {
        "metadata": {"name": name},
        "spec": {
            "updatePolicy": {"updateMode": mode},
            "resourcePolicy": {
                "containerPolicies": [
                    {"maxAllowed": {"cpu": "500m", "memory": "512Mi"}}
                ]
            },
        },
        "status": {
            "recommendation": {
                "containerRecommendations": [
                    {
                        "target": {"cpu": "250m", "memory": "200Mi"},
                        "upperBound": {"cpu": "400m", "memory": "320Mi"},
                        "lowerBound": {"cpu": "50m", "memory": "64Mi"},
                    }
                ]
            }
        },
    }


def _deploy(name="website", replicas=2):
    return SimpleNamespace(
        metadata=SimpleNamespace(name=name),
        spec=SimpleNamespace(
            replicas=replicas,
            template=SimpleNamespace(
                spec=SimpleNamespace(
                    containers=[
                        SimpleNamespace(
                            resources=SimpleNamespace(
                                requests={"cpu": "25m", "memory": "128Mi"},
                                limits={"cpu": "25m", "memory": "128Mi"},
                            )
                        ),
                    ]
                )
            ),
        ),
    )


def test_pod_meta_running():
    m = k8s.pod_meta(_pod())
    assert m["name"] == "website-abc"
    assert m["uid"] == "uid-website-abc"
    assert m["namespace"] == "website"
    assert m["labels"] == {"app.kubernetes.io/name": "website"}
    assert m["created"] == "2026-11-21T12:00:00+00:00"
    assert m["phase"] == "Running"
    assert m["state"] == "running"
    # interne Topologie darf nicht im oeffentlichen Payload landen
    assert "node" not in m and "ip" not in m
    assert "cpu_nano" not in m and "mem_bytes" not in m
    # requests/limits des Containers sind Show-Content (VPA-Vergleich auf der Seite)
    assert m["requests"] == {"cpu": "25m", "memory": "128Mi"}
    assert m["limits"] == {"cpu": "25m", "memory": "128Mi"}


def test_pod_meta_pending_waiting_reason():
    m = k8s.pod_meta(
        _pod(phase="Pending", waiting=SimpleNamespace(reason="ImagePullBackOff"))
    )
    assert m["state"] == "entering"
    assert m["reason"] == "ImagePullBackOff"


def test_pod_meta_deleting_is_leaving():
    assert k8s.pod_meta(_pod(deleting=True))["state"] == "leaving"
    assert k8s.pod_meta(_pod(phase="Succeeded"))["state"] == "leaving"


def test_pod_meta_missing_optional_fields():
    m = k8s.pod_meta(_pod(created=None, labels=None))
    assert m["created"] is None
    assert m["labels"] == {}
    assert m["phase"] == "Running"


def test_collect_pods_uses_selector_and_sorts(monkeypatch):
    calls = {}

    def fake_list(namespace, label_selector=None):
        calls["namespace"] = namespace
        calls["label_selector"] = label_selector
        return SimpleNamespace(
            items=[
                _pod(name="b", created="2026-11-21T13:00:00+00:00"),
                _pod(name="a", created="2026-11-21T12:00:00+00:00"),
            ]
        )

    monkeypatch.setattr(k8s.core, "list_namespaced_pod", fake_list)
    out = k8s.collect_pods()
    assert calls["namespace"] == k8s.NAMESPACE
    assert calls["label_selector"] == k8s.POD_SELECTOR
    assert [p["name"] for p in out["pods"]] == ["a", "b"]
    assert "error" not in out


def test_collect_pods_error_never_raises(monkeypatch):
    def boom(namespace, label_selector=None):
        raise RuntimeError("connection refused")

    monkeypatch.setattr(k8s.core, "list_namespaced_pod", boom)
    out = k8s.collect_pods()
    assert out["pods"] == []
    assert out["error"] == "pod collection failed"


def test_collect_hpa_picks_target_app(monkeypatch):
    monkeypatch.setattr(
        k8s.autoscaling,
        "list_namespaced_horizontal_pod_autoscaler",
        lambda ns: SimpleNamespace(
            items=[
                _hpa(name="other", target="other"),
                _hpa(name="website", target="website", desired=5),
            ]
        ),
    )
    out = k8s.collect_hpa()
    assert out["name"] == "website"
    assert out["min"] == 2 and out["max"] == 10
    assert out["current"] == 2 and out["desired"] == 5
    assert out["targets"] == {"cpu": 80, "memory": 80}
    assert out["currentMetrics"]["cpu"] == {"utilization": 45, "value": "12m"}
    assert "error" not in out


def test_collect_hpa_error_is_generic(monkeypatch):
    def boom(ns):
        raise RuntimeError(
            "403 forbidden: User system:serviceaccount:website:metric cannot list"
        )

    monkeypatch.setattr(
        k8s.autoscaling, "list_namespaced_horizontal_pod_autoscaler", boom
    )
    out = k8s.collect_hpa()
    assert out == {"error": "hpa collection failed"}
    # keine internen Details (RBAC-Meldung) im oeffentlichen Payload
    assert "403" not in str(out)


def test_collect_vpa_recommendation(monkeypatch):
    monkeypatch.setattr(
        k8s.custom,
        "list_namespaced_custom_object",
        lambda group, version, ns, plural: {
            "items": [_vpa_dict("load", "Off"), _vpa_dict("website")]
        },
    )
    out = k8s.collect_vpa()
    assert out["name"] == "website"
    assert out["updateMode"] == "Initial"
    assert out["maxAllowed"] == {"cpu": "500m", "memory": "512Mi"}
    assert out["target"] == {"cpu": "250m", "memory": "200Mi"}
    assert out["upper"]["cpu"] == "400m"
    assert out["lower"]["memory"] == "64Mi"


def test_collect_vpa_empty_recommendation(monkeypatch):
    # Recommender frisch gestartet: status.recommendation fehlt noch
    v = _vpa_dict()
    del v["status"]
    monkeypatch.setattr(
        k8s.custom,
        "list_namespaced_custom_object",
        lambda group, version, ns, plural: {"items": [v]},
    )
    out = k8s.collect_vpa()
    assert out["target"] == {} and out["upper"] == {} and out["lower"] == {}
    assert "error" not in out


def test_collect_vpa_error_is_generic(monkeypatch):
    def boom(group, version, ns, plural):
        raise RuntimeError("the server could not find the requested resource")

    monkeypatch.setattr(k8s.custom, "list_namespaced_custom_object", boom)
    assert k8s.collect_vpa() == {"error": "vpa collection failed"}


def test_collect_deploy_default_resources(monkeypatch):
    seen = {}

    def fake_read(name, ns):
        seen["name"], seen["ns"] = name, ns
        return _deploy(replicas=4)

    monkeypatch.setattr(k8s.apps_api, "read_namespaced_deployment", fake_read)
    out = k8s.collect_deploy()
    assert seen == {"name": k8s.APP_NAME, "ns": k8s.NAMESPACE}
    assert out["replicas"] == 4
    assert out["requests"] == {"cpu": "25m", "memory": "128Mi"}


def test_collect_state_sections_fail_independently(monkeypatch):
    """Fällt eine Sektion aus (z.B. HPA-RBAC fehlt), liefern die anderen
    trotzdem — jeweils mit eigenem generischem error-Feld, nie 500."""
    monkeypatch.setattr(
        k8s.core,
        "list_namespaced_pod",
        lambda ns, label_selector=None: SimpleNamespace(items=[_pod()]),
    )

    def boom(ns):
        raise RuntimeError("forbidden")

    monkeypatch.setattr(
        k8s.autoscaling, "list_namespaced_horizontal_pod_autoscaler", boom
    )
    monkeypatch.setattr(
        k8s.custom,
        "list_namespaced_custom_object",
        lambda group, version, ns, plural: {"items": []},
    )
    monkeypatch.setattr(
        k8s.apps_api, "read_namespaced_deployment", lambda name, ns: _deploy()
    )
    out = k8s.collect_state()
    assert out["pods"][0]["name"] == "website-abc"
    assert out["hpa"] == {"error": "hpa collection failed"}
    assert out["vpa"] == {"error": "no vpa found"}
    assert out["deploy"]["requests"]["cpu"] == "25m"
    assert "error" not in out  # Top-Level-error nur fuer pods (Offline-Anzeige)
