"""Canvas provider contract tests; no live credentials or network calls."""
import httpx
import pytest
from fastapi.testclient import TestClient

from pace_api.config import Settings
from pace_api.main import create_app

HOST = "canvas.txstate.edu"
BASE = f"https://{HOST}/api/v1"
URL = "/v1/canvas/personal"
TOKEN = "test-personal-token"
USER = "21070000000000001"
COURSE = "21070000000000002"
CONFIG = Settings("https://test.supabase.co", cors_origins=("http://localhost:3000",),
                  canvas_personal_enabled=True)


def body(**kwargs):
    return {"site": HOST, "token": TOKEN, **kwargs}


def sync_body(**kwargs):
    return body(courseIds=[COURSE], expectedAccountId=USER, **kwargs)


def mock_canvas(request):
    assert request.method == "GET"
    assert request.url.host == HOST
    assert request.headers["authorization"] == f"Bearer {TOKEN}"
    path = request.url.path
    if path == "/api/v1/users/self/profile":
        return httpx.Response(200, json={"id": int(USER), "name": "Student", "primary_email": "private"})
    if path == "/api/v1/courses":
        assert request.url.params["enrollment_type"] == "student" or request.url.params.get("page") == "2"
        if request.url.params.get("page") == "2":
            return httpx.Response(200, json=[{"id": 40, "name": "Another course", "course_code": "CS 40"}])
        return httpx.Response(200, json=[{"id": int(COURSE), "name": "Computer Science", "course_code": "CS 101"}],
                              headers={"Link": f'<{BASE}/courses?enrollment_type=student&page=2>; rel="next"'})
    if path == f"/api/v1/courses/{COURSE}/assignments":
        assert request.url.params["include[]"] == "submission"
        return httpx.Response(200, json=[
            {"id": 1, "name": "Homework", "description": "<p>Read chapter 2.</p><script>nope()</script><ul><li>Do Q1</li></ul>",
             "due_at": "2026-12-20T12:00:00-06:00", "submission": {"workflow_state": "unsubmitted", "missing": True}},
            {"id": 2, "name": "Graded quiz", "submission_types": ["online_quiz"], "quiz_id": 20,
             "due_at": "2026-12-21T12:00:00Z", "submission": {"workflow_state": "graded"}},
            {"id": 3, "name": "Graded discussion", "submission_types": ["discussion_topic"],
             "discussion_topic": {"id": 30}, "submission": {"excused": True}},
            {"id": 4, "name": "New Quiz", "submission_types": ["external_tool"],
             "is_quiz_assignment": True, "submission": {"workflow_state": "pending_review"}},
            {"id": 5, "name": "Hidden", "published": False},
        ])
    if path == f"/api/v1/courses/{COURSE}/quizzes":
        return httpx.Response(200, json=[
            {"id": 20, "title": "Graded quiz", "assignment_id": 2, "description": "<p>Quiz instructions</p>"},
            {"id": 21, "title": "Practice quiz", "description": "<p>Practice</p>"},
        ])
    if path == f"/api/v1/courses/{COURSE}/quizzes/21/submissions":
        return httpx.Response(200, json={"quiz_submissions": [
            {"user_id": int(USER), "workflow_state": "complete"},
            {"user_id": 99, "workflow_state": "complete", "score": 100},
        ]})
    if path == f"/api/v1/courses/{COURSE}/discussion_topics":
        return httpx.Response(200, json=[
            {"id": 30, "assignment_id": 3, "title": "Graded discussion", "message": "<p>Discussion prompt</p>"},
            {"id": 31, "title": "Discussion", "message": "<p>Introduce yourself.</p>"},
            {"id": 32, "title": "Announcement", "is_announcement": True},
        ])
    raise AssertionError(f"Unexpected Canvas endpoint: {path}")


def client(handler=mock_canvas, config=CONFIG):
    return TestClient(create_app(config, httpx.MockTransport(handler)))


def test_discovery_verifies_identity_and_follows_pages():
    with client() as api:
        result = api.post(URL, json=body())
        assert result.status_code == 200
        assert result.headers["cache-control"] == "no-store"
        assert result.json()["accountId"] == USER
        assert [course["id"] for course in result.json()["courses"]] == [COURSE, "40"]
        assert "primary_email" not in result.text
        assert TOKEN not in result.text


def test_import_includes_instructions_dates_status_and_no_duplicates():
    with client() as api:
        result = api.post(URL, json=sync_body())
        assert result.status_code == 200, result.text
        snapshot = result.json()
        assert snapshot["courseIds"] == [COURSE]
        assert snapshot["warnings"] == []
        records = {item["id"]: item for item in snapshot["assignments"]}
        assert len(records) == 6
        prefix = f"{HOST}:{COURSE}:"
        homework = records[prefix + "1"]
        assert homework["dueAt"] == "2026-12-20T18:00:00Z"
        assert homework["instructions"] == "Read chapter 2.\n• Do Q1"
        assert homework["submissionStatus"] == "missing"
        assert records[prefix + "2"]["kind"] == "quiz"
        assert records[prefix + "2"]["instructions"] == "Quiz instructions"
        assert records[prefix + "2"]["submissionStatus"] == "graded"
        assert records[prefix + "3"]["kind"] == "discussion"
        assert records[prefix + "3"]["submissionStatus"] == "excused"
        assert records[prefix + "4"]["kind"] == "quiz"
        assert records[prefix + "quiz:21"]["submitted"] is True
        assert records[prefix + "discussion:31"]["submissionStatus"] == "not_applicable"
        assert all(item["url"].startswith(f"https://{HOST}/courses/") for item in records.values())
        assert TOKEN not in result.text


def test_account_mismatch_and_stale_course_selection():
    with client() as api:
        assert api.post(URL, json=body(expectedAccountId="99")).json()["code"] == "CANVAS_ACCOUNT_MISMATCH"
        assert api.post(URL, json=body(expectedAccountId=USER, courseIds=["99"])).json()["code"] == "CANVAS_COURSES_CHANGED"
        assert api.post(URL, json=body(courseIds=[COURSE])).status_code == 400


@pytest.mark.parametrize("site", ["http://canvas.txstate.edu", "127.0.0.1", "canvas.txstate.edu.evil.test", "https://canvas.txstate.edu@evil.test"])
def test_unsupported_host_never_calls_upstream(site):
    with client(lambda _: pytest.fail("Network request to unapproved host")) as api:
        response = api.post(URL, json={"site": site, "token": TOKEN})
        assert response.status_code == 400


def test_secret_is_not_echoed_on_validation_errors():
    bad_token = TOKEN + "\nleak-me"
    with client(lambda _: pytest.fail("Invalid token should not reach Canvas")) as api:
        result = api.post(URL, json={"site": HOST, "token": bad_token})
        assert result.status_code == 422
        assert TOKEN not in result.text
        assert "leak-me" not in result.text


def test_preview_disabled_by_default():
    with client(config=Settings("https://test.supabase.co")) as api:
        assert api.get(URL).json() == {"enabled": False}
        assert api.post(URL, json=body()).status_code == 403


def test_expired_token_response():
    with client(lambda _: httpx.Response(401, json={"error": TOKEN})) as api:
        response = api.post(URL, json=body())
        assert response.status_code == 401
        assert response.json()["code"] == "CANVAS_TOKEN_INVALID"
        assert TOKEN not in response.text


def test_rate_limit_long_retry_is_reported_without_waiting():
    with client(lambda _: httpx.Response(429, headers={"Retry-After": "60"})) as api:
        result = api.post(URL, json=body())
        assert result.status_code == 429
        assert result.headers["retry-after"] == "60"


def test_rate_limit_short_retry_recovers(monkeypatch):
    async def skip_sleep(_):
        return None
    monkeypatch.setattr("pace_api.canvas.client.asyncio.sleep", skip_sleep)
    attempts = 0

    def handler(request):
        nonlocal attempts
        if request.url.path == "/api/v1/users/self/profile":
            attempts += 1
            if attempts == 1:
                return httpx.Response(429, headers={"Retry-After": "1"})
        return mock_canvas(request)
    with client(handler) as api:
        assert api.post(URL, json=body()).status_code == 200
        assert attempts == 2


def test_unsafe_pagination_and_redirect_never_followed():
    def handler(request):
        if request.url.path == "/api/v1/courses":
            return httpx.Response(200, json=[], headers={"Link": '<https://evil.test/api/v1/courses>; rel="next"'})
        return mock_canvas(request)
    with client(handler) as api:
        assert api.post(URL, json=body()).json()["code"] == "CANVAS_PAGINATION"
    with client(lambda _: httpx.Response(302, headers={"Location": "https://evil.test"})) as api:
        assert api.post(URL, json=body()).status_code == 502


def test_optional_permissions_report_warning_and_core_failure_is_atomic():
    def partial(request):
        if request.url.path.endswith("/discussion_topics"):
            return httpx.Response(403)
        return mock_canvas(request)
    with client(partial) as api:
        result = api.post(URL, json=sync_body())
        assert result.status_code == 200
        assert result.json()["warnings"]
        assert len(result.json()["assignments"]) == 5

    def failed(request):
        if request.url.path.endswith("/assignments"):
            return httpx.Response(503)
        return mock_canvas(request)
    with client(failed) as api:
        result = api.post(URL, json=sync_body())
        assert result.status_code == 502
        assert "assignments" not in result.json()


def test_untrusted_web_origin_is_rejected():
    with client(lambda _: pytest.fail("Unexpected Canvas request")) as api:
        assert api.post(URL, json=body(), headers={"Origin": "https://untrusted.example"}).status_code == 403
