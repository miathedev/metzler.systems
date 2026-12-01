"""test_api.py — API-Routen-Tests fuer app/main.py (k8s-Aufrufe gemockt)."""

import main
import pytest
from fastapi.testclient import TestClient


@pytest.fixture()
def client(monkeypatch):
    monkeypatch.setattr(main, "collect_pods", lambda: {
        "time": "2026-11-21T12:00:00+00:00",
        "pods": [{"name": "website-abc", "state": "running"}],
    })
    return TestClient(main.app)


def test_health(client):
    r = client.get("/health")
    assert r.status_code == 200
    assert r.json() == {"status": "ok"}


def test_state_mocked(client):
    r = client.get("/state")
    assert r.status_code == 200
    body = r.json()
    assert body["pods"][0]["name"] == "website-abc"


def test_state_error_is_200_with_error_field(client, monkeypatch):
    """K8s-API weg: /state liefert 200 mit generischem error-Feld, nie 500."""
    monkeypatch.setattr(main, "collect_pods", lambda: {
        "time": "t", "pods": [], "error": "pod collection failed",
    })
    r = client.get("/state")
    assert r.status_code == 200
    assert r.json()["error"] == "pod collection failed"


def test_stripped_routes_are_gone(client):
    # /history und /stream sind ausgebaut, Doku-Endpunkte deaktiviert
    assert client.get("/history").status_code == 404
    assert client.get("/stream").status_code == 404
    assert client.get("/openapi.json").status_code == 404
