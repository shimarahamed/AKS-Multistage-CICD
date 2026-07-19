import json
from app import app


def client():
    app.config["TESTING"] = True
    return app.test_client()


def test_root_returns_service_b():
    resp = client().get("/")
    data = json.loads(resp.data)
    assert resp.status_code == 200
    assert data["service"] == "b"
    assert data["status"] == "healthy"


def test_healthz():
    assert client().get("/healthz").status_code == 200


def test_readyz():
    assert client().get("/readyz").status_code == 200
