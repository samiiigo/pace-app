"""Exercise both clients without sending real assignments or spending credits."""
import json
from dataclasses import replace

import httpx
import pytest
from fastapi.testclient import TestClient

from pace_api.main import create_app
from pace_api.web_auth import ACCESS
from test_auth import PUBLIC_JWK, token
from test_web_auth import CONFIG, HEADERS

SETTINGS = replace(CONFIG, openrouter_key="test-key")
WEB = "/v1/auth/assignment-plan"
NATIVE = "/v1/native-auth/assignment-plan"
SOURCE = {"title": "Lab", "instructions": "Check code. https://example.org/private student@example.org"}
STEP = {"title": "Run the tests", "minutes": 20, "evidence": "Check code."}


GUIDE = {
    "summary": "Check the lab code.", "complexity": 4, "rationale": "One short testing task.",
    "concepts": ["A test compares an observed output to an expected result."],
    "example": "For addition, check that 2 + 3 returns 5.", "missing": [],
}


def client(step=STEP, config=SETTINGS, status=200, guide=GUIDE):
    def handle(request):
        if request.url.path.endswith("/jwks.json"):
            return httpx.Response(200, json={"keys": [PUBLIC_JWK]})
        assert request.url == "https://openrouter.ai/api/v1/chat/completions"
        assert request.headers["Authorization"] == "Bearer test-key"
        assert not request.headers.get("cookie")
        body = json.loads(request.content)
        assert body["model"] == config.openrouter_model
        assert body["response_format"]["type"] == "json_schema"
        assert json.loads(body["messages"][1]["content"]) == {
            "title": "Lab", "instructions": "Check code. [redacted] [redacted]",
        }
        content = json.dumps({"steps": [step], "guide": guide})
        return httpx.Response(status, json={"choices": [{"message": {"content": content}}]})

    return TestClient(create_app(config, httpx.MockTransport(handle)))


@pytest.mark.parametrize("native", [False, True])
def test_review_plan(native):
    with client() as app:
        if native:
            result = app.post(NATIVE, headers={"Authorization": "Bearer " + token()}, json=SOURCE)
        else:
            app.cookies.set(ACCESS, token())
            result = app.post(WEB, headers=HEADERS, json=SOURCE)
        assert result.status_code == 200
        assert result.json() == {"steps": [STEP], "guide": GUIDE}
        assert result.headers["cache-control"] == "no-store"


def test_protect_plan():
    with client() as app:
        assert app.post(WEB, headers=HEADERS, json=SOURCE).status_code == 401
        assert app.post(WEB, json=SOURCE).status_code == 403
        assert app.post(NATIVE, headers=HEADERS, json=SOURCE).status_code == 403
        assert app.post(NATIVE, json=SOURCE).status_code == 401
        invalid = app.post(WEB, headers=HEADERS, json={**SOURCE, "course": "private"})
        assert invalid.status_code == 422
        assert "private" not in invalid.text


@pytest.mark.parametrize("change", [{"minutes": -1}, {"evidence": "invented"}, {"title": " "}, {"minutes": True}])
def test_reject_bad_suggestion(change):
    with client({**STEP, **change}) as app:
        app.cookies.set(ACCESS, token())
        result = app.post(WEB, headers=HEADERS, json=SOURCE)
        assert result.status_code == 502
        assert "invented" not in result.text


def test_missing_key_and_provider_errors():
    for config, status, expected in [
        (CONFIG, 200, 503), (SETTINGS, 402, 503), (SETTINGS, 429, 429), (SETTINGS, 500, 502)
    ]:
        with client(config=config, status=status) as app:
            app.cookies.set(ACCESS, token())
            result = app.post(WEB, headers=HEADERS, json=SOURCE)
            assert result.status_code == expected
            assert "test-key" not in result.text
            assert "Check code" not in result.text


def test_local_preview_is_explicit_and_limited_to_loopback():
    config = replace(SETTINGS, local_ai=True, cors_origins=("http://localhost:3000",))
    headers = {"Origin": "http://localhost:3000"}
    api = create_app(config, httpx.MockTransport(lambda request: httpx.Response(429)))
    with TestClient(api, base_url="http://localhost", client=("127.0.0.1", 4000)) as app:
        assert app.post(WEB, headers=headers, json=SOURCE).status_code == 429
        assert api.state.analysis_usage["local-preview"][1] == 1
        assert app.post("https://public.example/v1/auth/assignment-plan", headers=headers, json=SOURCE).status_code == 401
    with TestClient(api, base_url="http://localhost", client=("192.0.2.1", 4000)) as app:
        assert app.post(WEB, headers=headers, json=SOURCE).status_code == 401

@pytest.mark.parametrize("change", [{"complexity": 0}, {"complexity": 11}, {"complexity": True},
                                    {"summary": " "}, {"concepts": [""]}, {"example": ""}])
def test_reject_invalid_guide(change):
    with client(guide={**GUIDE, **change}) as app:
        app.cookies.set(ACCESS, token())
        assert app.post(WEB, headers=HEADERS, json=SOURCE).status_code == 502
