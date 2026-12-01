"""test_k8s.py — pod_meta()/collect_pods() aus app/k8s.py mit Fake-Pods
(SimpleNamespace), ohne Cluster."""

from datetime import datetime
from types import SimpleNamespace

import k8s

_UNSET = object()


def _pod(name="website-abc", phase="Running", reason=None, waiting=None,
         deleting=False, created="2026-11-21T12:00:00+00:00", labels=_UNSET):
    ts = datetime.fromisoformat(created) if created else None
    return SimpleNamespace(
        metadata=SimpleNamespace(
            uid=f"uid-{name}", name=name, namespace="website",
            labels={"app.kubernetes.io/name": "website"} if labels is _UNSET else labels,
            creation_timestamp=ts,
            deletion_timestamp=ts if deleting else None,
        ),
        spec=SimpleNamespace(node_name="node-1"),
        status=SimpleNamespace(
            phase=phase, reason=reason, pod_ip="127.0.0.1",
            container_statuses=[
                SimpleNamespace(state=SimpleNamespace(waiting=waiting)),
            ] if waiting else [],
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


def test_pod_meta_pending_waiting_reason():
    m = k8s.pod_meta(_pod(phase="Pending",
                          waiting=SimpleNamespace(reason="ImagePullBackOff")))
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
        return SimpleNamespace(items=[
            _pod(name="b", created="2026-11-21T13:00:00+00:00"),
            _pod(name="a", created="2026-11-21T12:00:00+00:00"),
        ])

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
