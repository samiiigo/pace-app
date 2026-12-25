"""Browser auth contract with a fake Supabase provider; no real accounts."""
import json

import httpx
import pytest
from fastapi.testclient import TestClient

from pace_api.config import Settings
from pace_api.main import create_app
from pace_api.web_auth import ACCESS, REFRESH, PKCE, NATIVE_REDIRECT
from test_auth import PUBLIC_JWK, USER_ID, token

ORIGIN = "https://app.pace.example"
CONFIG = Settings("https://test.supabase.co", "sb_publishable_test", cors_origins=(ORIGIN,))
HEADERS = {"Origin": ORIGIN}
PASSWORD = "private-password"
EMAIL = "student@example.com"
CREDS = {"email": EMAIL, "password": PASSWORD}


@pytest.fixture
def browser():
    calls = []
    state = {"confirm": True, "outage": False, "bad_code": False}

    def handle(request):
        calls.append(request)
        path = request.url.path
        body = json.loads(request.content) if request.content else {}
        if path.endswith("/jwks.json"):
            return httpx.Response(200, json={"keys": [PUBLIC_JWK]})
        assert request.headers["apikey"] == CONFIG.publishable_key
        assert not request.headers.get("cookie")
        if state["outage"]:
            return httpx.Response(503)
        if path.endswith("/token"):
            if request.url.params["grant_type"] == "password":
                if body["password"] != PASSWORD:
                    return httpx.Response(400, json={"error_code": "invalid_credentials"})
            elif request.url.params["grant_type"] == "pkce":
                assert body["auth_code"] == "one-time-code"
                assert len(body["code_verifier"]) >= 43
            else:
                assert body == {"refresh_token": "provider-refresh"}
            return httpx.Response(200, json={"access_token": token(), "refresh_token": "provider-refresh", "expires_in": 600})
        if path.endswith("/signup"):
            assert body == CREDS
            return httpx.Response(200, json={"id": USER_ID})
        if path.endswith("/verify"):
            if state["bad_code"]:
                return httpx.Response(403, json={"error_code": "otp_expired"})
            assert body["token"] == "123456"
            assert body["type"] in ("email", "recovery")
            return httpx.Response(200, json={"access_token": token(), "refresh_token": "provider-refresh", "expires_in": 600})
        if path.endswith("/user"):
            assert request.method == "PUT"
            assert body == {"password": PASSWORD}
            assert request.headers["authorization"].startswith("Bearer ")
        if path.endswith("/logout"):
            assert request.url.params["scope"] == "local"
            assert request.headers["authorization"].startswith("Bearer ")
        return httpx.Response(200, json={})

    with TestClient(create_app(CONFIG, httpx.MockTransport(handle)), base_url="https://api.pace.example") as client:
        yield client, calls, state


def post(client, path, body=None, headers=HEADERS):
    return client.post("/v1/auth/" + path, json=body or {}, headers=headers)


def test_login_restore_refresh_logout(browser):
    client, calls, _ = browser
    response = post(client, "login", CREDS)
    assert response.status_code == 200
    assert response.json()["user"]["id"] == USER_ID
    assert "access_token" not in response.text and "refresh_token" not in response.text
    assert response.headers["cache-control"] == "no-store"
    for cookie in response.headers.get_list("set-cookie"):
        assert "HttpOnly" in cookie and "Secure" in cookie and "SameSite=strict" in cookie
        assert "Path=/v1/auth" in cookie
    assert post(client, "session").json()["user"]["id"] == USER_ID
    assert len(calls) == 2  # password grant + JWKS; restore uses cached signing keys
    client.cookies.delete(ACCESS, path="/v1/auth", domain="api.pace.example")
    assert post(client, "session").json()["user"]["id"] == USER_ID
    assert calls[-1].url.params["grant_type"] == "refresh_token"
    assert post(client, "logout").status_code == 200
    assert post(client, "session").json() == {"user": None}
    assert not client.cookies.get(REFRESH)


def test_csrf_and_validation(browser):
    client, calls, _ = browser
    for headers in ({}, {"Origin": "https://attacker.example"}):
        assert post(client, "login", CREDS, headers).status_code == 403
        assert post(client, "session", headers=headers).status_code == 403
        assert post(client, "logout", headers=headers).status_code == 403
    invalid = post(client, "signup", {"email": EMAIL, "password": "secret"})
    assert invalid.status_code == 422 and "secret" not in invalid.text
    assert not calls


def test_signup_verify_recovery(browser):
    client, calls, state = browser
    response = post(client, "signup", CREDS)
    assert response.json() == {"verificationRequired": True}
    assert "set-cookie" not in response.headers
    assert post(client, "resend", {"email": EMAIL}).status_code == 200
    assert post(client, "verify", {"email": EMAIL, "code": "123456"}).json()["user"]["id"] == USER_ID
    assert post(client, "logout").status_code == 200
    assert post(client, "recover", {"email": EMAIL}).status_code == 200
    state["bad_code"] = True
    assert post(client, "reset", {**CREDS, "code": "123456"}).status_code == 400
    state["bad_code"] = False
    response = post(client, "reset", {**CREDS, "code": "123456"})
    assert response.json() == {"reset": True}
    assert calls[-1].url.path.endswith("/logout")
    assert post(client, "session").json() == {"user": None}


def test_failed_auth_and_provider_outage(browser):
    client, calls, state = browser
    assert post(client, "login", {**CREDS, "password": "wrong"}).status_code == 401
    assert not client.cookies
    assert post(client, "login", CREDS).status_code == 200
    client.cookies.delete(ACCESS, path="/v1/auth", domain="api.pace.example")
    state["outage"] = True
    response = post(client, "session")
    assert response.status_code == 503
    assert client.cookies.get(REFRESH) == "provider-refresh"


def test_auth_unconfigured():
    with TestClient(create_app(Settings(CONFIG.supabase_url, cors_origins=(ORIGIN,)))) as client:
        assert post(client, "login", CREDS).status_code == 503

def test_web_oauth_binds_code_to_http_only_verifier(browser):
    import base64
    import hashlib
    from urllib.parse import parse_qs, urlsplit

    client, calls, _ = browser
    assert post(client, "oauth/finish", {"code": "one-time-code"}).status_code == 400
    start = post(client, "oauth/start", {"provider": "azure"})
    params = parse_qs(urlsplit(start.json()["url"]).query)
    verifier = client.cookies.get(PKCE)
    assert params["provider"] == ["azure"]
    assert params["scopes"] == ["email"]
    assert params["redirect_to"] == [ORIGIN + "/login"]
    assert params["code_challenge_method"] == ["s256"]
    assert params["code_challenge"] == [base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).decode().rstrip("=")]
    assert verifier not in start.text and "HttpOnly" in start.headers["set-cookie"]
    result = post(client, "oauth/finish", {"code": "one-time-code"})
    assert result.json()["user"]["id"] == USER_ID
    assert not client.cookies.get(PKCE)
    assert "accessToken" not in result.text


def test_native_oauth_and_session(browser):
    from urllib.parse import parse_qs, urlsplit

    client, calls, _ = browser
    def native(path, body, headers=None):
        return client.post("/v1/native-auth/" + path, json=body, headers=headers or {})

    assert native("login", CREDS, HEADERS).status_code == 403
    assert native("oauth/start", {"provider": "google"}).status_code == 400
    start = native("oauth/start", {"provider": "google", "challenge": "a" * 43})
    params = parse_qs(urlsplit(start.json()["url"]).query)
    assert params["redirect_to"] == [NATIVE_REDIRECT]
    assert params["code_challenge"] == ["a" * 43]
    assert "set-cookie" not in start.headers
    result = native("oauth/finish", {"code": "one-time-code", "verifier": "b" * 43})
    assert result.status_code == 200
    assert result.json()["user"]["id"] == USER_ID
    assert "set-cookie" not in result.headers
    tokens = {k: result.json()[k] for k in ("accessToken", "refreshToken")}
    assert native("session", tokens).json()["user"]["id"] == USER_ID
    assert native("logout", tokens).json()["signedOut"]
    assert native("login", CREDS).json()["user"]["id"] == USER_ID
