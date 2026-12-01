"""test_config.py — _app_name() aus app/config.py: APP_NAME aus dem Label-Selector
gezogen, inkl. Fallbacks. Ohne Cluster (POD_SELECTOR wird monkeypatcht)."""

import config


def test_app_name_from_selector(monkeypatch):
    monkeypatch.setattr(config, "POD_SELECTOR", "app.kubernetes.io/name=website")
    assert config._app_name() == "website"


def test_app_name_among_multiple_selectors(monkeypatch):
    monkeypatch.setattr(config, "POD_SELECTOR", "foo=bar,app.kubernetes.io/name=my-app")
    assert config._app_name() == "my-app"


def test_app_name_fallback_without_app_label(monkeypatch):
    # Selektor ohne app.kubernetes.io/name (oder leer) -> Default "website",
    # damit ein umkonfiguriertes Release nicht an einem falschen Namen haengt
    monkeypatch.setattr(config, "POD_SELECTOR", "foo=bar")
    assert config._app_name() == "website"
    monkeypatch.setattr(config, "POD_SELECTOR", "")
    assert config._app_name() == "website"
