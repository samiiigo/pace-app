import time
from uuid import uuid4

import httpx
import jwt
import pytest
from cryptography.hazmat.primitives.asymmetric import ec
from fastapi.testclient import TestClient

from pace_api.config import Settings
from pace_api.main import create_app

SETTINGS = Settings("https://test.supabase.co", cors_origins=("http://localhost:3000",))
USER_ID = str(uuid4())
SESSION_ID = str(uuid4())
KID = "test-key"
PRIVATE_KEY = ec.generate_private_key(ec.SECP256R1())
PUBLIC_JWK = jwt.algorithms.ECAlgorithm.to_jwk(PRIVATE_KEY.public_key(), as_dict=True)
PUBLIC_JWK.update(kid=KID, alg="ES256", use="sig")


def token(overrides=None, key=PRIVATE_KEY, kid=KID, alg="ES256"):
    now = int(time.time())
    claims = {
        "iss": SETTINGS.issuer, "aud": "authenticated", "iat": now,
        "exp": now + 600, "sub": USER_ID, "session_id": SESSION_ID,
        "role": "authenticated", "is_anonymous": False, "email": "student@example.com",
    }
    claims.update(overrides or {})
    return jwt.encode(claims, key, algorithm=alg, headers={"kid": kid})


def auth(value):
    return {"Authorization": f"Bearer {value}"}


@pytest.fixture
def api():
    calls = []

    def handle(request):
        calls.append(request)
        assert str(request.url) == SETTINGS.issuer + "/.well-known/jwks.json"
        return httpx.Response(200, json={"keys": [PUBLIC_JWK]})

    with TestClient(create_app(SETTINGS, httpx.MockTransport(handle))) as client:
        yield client, calls


def test_health_and_missing_token(api):
    client, calls = api
    assert client.get("/health/live").status_code == 200
    assert client.get("/health/ready").status_code == 200
    response = client.get("/v1/me")
    assert response.status_code == 401
    assert response.headers["www-authenticate"] == "Bearer"
    assert not calls


def test_valid_tokens_cached_and_identity_is_per_request(api):
    client, calls = api
    response = client.get("/v1/me", headers=auth(token()))
    assert response.status_code == 200
    assert response.json() == {"id": USER_ID, "email": "student@example.com"}
    assert response.headers["cache-control"] == "no-store"
    second = str(uuid4())
    assert client.get("/v1/me", headers=auth(token({"sub": second}))).json()["id"] == second
    assert len(calls) == 1


@pytest.mark.parametrize("overrides", [
    {"exp": 1},
    {"iat": int(time.time()) + 6000},
    {"iss": "https://another.supabase.co/auth/v1"},
    {"aud": "another-service"},
    {"role": "service_role"},
    {"role": "anon"},
    {"is_anonymous": True},
    {"sub": "not-a-uuid"},
    {"session_id": None},
])
def test_invalid_claims(api, overrides):
    client, _ = api
    assert client.get("/v1/me", headers=auth(token(overrides))).status_code == 401


def test_forged_signature_and_unknown_key(api):
    client, calls = api
    forged = token(key=ec.generate_private_key(ec.SECP256R1()))
    assert client.get("/v1/me", headers=auth(forged)).status_code == 401
    assert client.get("/v1/me", headers=auth(token(kid="unknown"))).status_code == 401
    assert len(calls) == 1


def test_malformed_and_legacy_without_key(api):
    client, calls = api
    assert client.get("/v1/me", headers=auth("bad-token")).status_code == 401
    assert client.get("/v1/me", headers=auth(token(key="x" * 32, alg="HS256"))).status_code == 401
    assert not calls


def test_legacy_verification_requires_provider_confirmation():
    config = Settings(SETTINGS.supabase_url, publishable_key="sb_publishable_test")
    value = token(key="x" * 32, alg="HS256")

    def handle(request):
        assert str(request.url) == SETTINGS.issuer + "/user"
        assert request.headers["apikey"] == config.publishable_key
        assert request.headers["authorization"] == f"Bearer {value}"
        return httpx.Response(200, json={"id": USER_ID})

    with TestClient(create_app(config, httpx.MockTransport(handle))) as client:
        assert client.get("/v1/me", headers=auth(value)).status_code == 200

    with TestClient(create_app(config, httpx.MockTransport(
        lambda request: httpx.Response(401)
    ))) as client:
        assert client.get("/v1/me", headers=auth(value)).status_code == 401


def test_provider_outage_fails_closed():
    with TestClient(create_app(SETTINGS, httpx.MockTransport(
        lambda request: httpx.Response(503)
    ))) as client:
        assert client.get("/v1/me", headers=auth(token())).status_code == 503


def test_cors_is_restricted(api):
    client, _ = api
    preflight = {
        "Origin": "http://localhost:3000",
        "Access-Control-Request-Method": "GET",
        "Access-Control-Request-Headers": "authorization",
    }
    response = client.options("/v1/me", headers=preflight)
    assert response.headers["access-control-allow-origin"] == "http://localhost:3000"
    preflight["Origin"] = "https://untrusted.example"
    assert client.options("/v1/me", headers=preflight).status_code == 400
