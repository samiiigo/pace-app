"""Canvas provider contract tests; no live credentials or network calls."""
import asyncio
import json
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


def test_sync_logs_safe_request_metrics(caplog):
    def handler(request):
        response = mock_canvas(request)
        response.headers.update({"X-Request-Cost": "2.5", "X-Rate-Limit-Remaining": "400"})
        return response

    with caplog.at_level("INFO", logger="uvicorn.error.pace.canvas"):
        with client(handler) as api:
            assert api.post(URL, json=sync_body()).status_code == 200
    assert "endpoint=assignments status=200" in caplog.text
    assert "cost=2.5 quota_remaining=400.0" in caplog.text
    assert "mode=snapshot outcome=success courses=1 requests=7 throttles=0" in caplog.text
    for sensitive in (TOKEN, USER, COURSE, HOST, "Read chapter 2"):
        assert sensitive not in caplog.text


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


def test_rate_limit_short_retry_recovers():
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


@pytest.mark.parametrize("limit", [1, 2])
def test_independent_coursework_requests_are_bounded(limit):
    from dataclasses import replace
    active = peak = 0
    async def handler(request):
        nonlocal active, peak
        active += 1
        peak = max(peak, active)
        try:
            await asyncio.sleep(0.01)
            return mock_canvas(request)
        finally:
            active -= 1
    with client(handler, replace(CONFIG, canvas_max_concurrency=limit)) as api:
        result = api.post(URL, json=sync_body())
        assert result.status_code == 200, result.text
        assert len(result.json()["assignments"]) == 6
    assert peak == limit
    assert active == 0


def test_quota_gate_reduces_concurrency_and_recovers_slowly():
    from pace_api.canvas.client import RequestGate
    async def exercise():
        gate = RequestGate(4)
        assert gate.window == 2
        healthy = httpx.Response(200, headers={"X-Rate-Limit-Remaining": "500", "X-Request-Cost": "2"})
        for _ in range(20):
            await gate.observe(healthy, 0)
        assert gate.window == 4
        await gate.observe(httpx.Response(200, headers={"X-Rate-Limit-Remaining": "70"}), 0)
        assert gate.window == 1
        for _ in range(4):
            await gate.observe(healthy, 0)
        assert gate.window == 1
        await gate.observe(healthy, 0)
        assert gate.window == 2
        await gate.observe(httpx.Response(429, headers={"Retry-After": "2"}), 0)
        assert gate.window == 1
        assert gate.blocked_until >= asyncio.get_running_loop().time() + 1.9
    asyncio.run(exercise())


def test_quiz_status_requests_finish_ready_courses_before_new_inventory_reads():
    from pace_api.canvas.client import RequestGate

    async def exercise():
        gate = RequestGate(1)
        order = []

        async def queued(label, priority=False):
            async with gate.slot(priority=priority):
                order.append(label)

        async with gate.slot():
            inventory = asyncio.create_task(queued("inventory"))
            await asyncio.sleep(0)
            followup = asyncio.create_task(queued("quiz status", priority=True))
            await asyncio.sleep(0)
            assert gate.priority_waiting == 1
        await asyncio.gather(inventory, followup)
        assert order == ["quiz status", "inventory"]
        assert gate.active == gate.priority_waiting == 0

        async with gate.slot():
            cancelled = asyncio.create_task(queued("cancelled", priority=True))
            await asyncio.sleep(0)
            cancelled.cancel()
            await asyncio.gather(cancelled, return_exceptions=True)
            assert gate.priority_waiting == 0
        async with gate.slot():
            assert gate.active == 1

    asyncio.run(exercise())


def test_default_gate_grows_only_on_explicit_healthy_quota():
    from pace_api.canvas.client import RequestGate

    async def exercise():
        gate = RequestGate(CONFIG.canvas_max_concurrency)
        assert gate.maximum == 4
        for _ in range(12):
            await gate.observe(httpx.Response(200), 0)
        assert gate.window == 2
        healthy = {"X-Rate-Limit-Remaining": "500", "X-Request-Cost": "2"}
        for i in range(10):
            # Ordinary optional-resource permission denials are not throttling.
            await gate.observe(httpx.Response(403 if i % 3 == 1 else 200, headers=healthy), 0)
        assert gate.window == 4
        await gate.observe(httpx.Response(403, headers={"X-Rate-Limit-Remaining": "0"}), 0)
        assert gate.window == 1

    asyncio.run(exercise())


def test_parallel_failure_cancels_siblings():
    from pace_api.canvas.client import ordered_gather
    async def exercise():
        started = asyncio.Event()
        stopped = asyncio.Event()
        async def long_request():
            started.set()
            try:
                await asyncio.sleep(30)
            finally:
                stopped.set()
        async def failed_request():
            await started.wait()
            raise RuntimeError("request failed")
        with pytest.raises(RuntimeError):
            await ordered_gather(long_request(), failed_request())
        assert stopped.is_set()
    asyncio.run(exercise())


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


@pytest.mark.parametrize("denied_status", [403, 404])
def test_quiz_list_denial_uses_student_planner_without_duplicates(denied_status):
    def handler(request):
        path = request.url.path
        if path.endswith("/quizzes"):
            return httpx.Response(denied_status)
        if path == "/api/v1/planner/items":
            assert request.url.params["context_codes[]"] == f"course_{COURSE}"
            assert request.url.params.get("start_date")
            assert request.url.params.get("end_date")
            return httpx.Response(200, json=[
                {"course_id": COURSE, "plannable_type": "quiz", "plannable_id": 20,
                 "plannable": {"id": 20, "assignment_id": 2, "title": "Graded quiz",
                               "description": "<p>Quiz instructions</p>"},
                 "submissions": {"submitted": False}},
                {"course_id": COURSE, "plannable_type": "quiz", "plannable_id": "21",
                 "plannable": {"id": 21, "title": "Practice quiz", "quiz_type": "practice_quiz",
                               "due_at": "2026-12-22T12:00:00Z", "description": "<p>Practice</p>"},
                 "submissions": {"submitted": True}},
                {"course_id": COURSE, "plannable_type": "quiz", "plannable_id": 22,
                 "plannable": {"id": 22, "title": "Undated survey", "quiz_type": "survey"},
                 "plannable_date": "2026-12-22T12:00:00Z", "submissions": False,
                 "planner_override": {"marked_complete": True}},
                {"course_id": COURSE, "plannable_type": "quiz", "plannable_id": 23,
                 "plannable": {"id": 23, "assignment_id": 99, "title": "Unavailable graded quiz"}},
                {"course_id": "40", "plannable_type": "quiz", "plannable_id": 24,
                 "plannable": {"id": 24, "title": "Other course"}},
                {"course_id": COURSE, "plannable_type": "assignment", "plannable_id": 25,
                 "plannable": {"id": 25, "title": "Not a quiz"}},
                {"course_id": COURSE, "plannable_type": "quiz", "plannable_id": 26,
                 "plannable": {"id": 26, "title": "Hidden quiz", "published": False}},
            ])
        return mock_canvas(request)

    with client(handler) as api:
        response = api.post(URL, json=sync_body())
        assert response.status_code == 200, response.text
        data = response.json()
        prefix = f"{HOST}:{COURSE}:"
        items = {item["id"]: item for item in data["assignments"]}
        assert len(items) == 7
        assert items[prefix + "2"]["submissionStatus"] == "graded"
        assert items[prefix + "2"]["instructions"] == "Quiz instructions"
        assert items[prefix + "quiz:21"]["submissionStatus"] == "submitted"
        assert items[prefix + "quiz:21"]["dueAt"] == "2026-12-22T12:00:00Z"
        assert items[prefix + "quiz:22"]["submissionStatus"] == "unknown"
        assert items[prefix + "quiz:22"]["dueAt"] is None
        assert len(data["warnings"]) == 1
        assert "2 additional from Planner" in data["warnings"][0]


def test_both_quiz_and_planner_denied_keeps_assignment_backed_quizzes():
    def handler(request):
        if request.url.path.endswith("/quizzes") or request.url.path == "/api/v1/planner/items":
            return httpx.Response(403)
        return mock_canvas(request)

    with client(handler) as api:
        response = api.post(URL, json=sync_body())
        assert response.status_code == 200
        data = response.json()
        quizzes = [item for item in data["assignments"] if item["kind"] == "quiz"]
        assert len(quizzes) == 2
        assert "Planner also unavailable" in data["warnings"][0]
        assert "2 assignment-backed quizzes" in data["warnings"][0]


@pytest.mark.parametrize("deny_batch", [False, True])
def test_planner_fallback_batches_courses_without_cross_course_items(deny_batch):
    planner_calls = []
    def handler(request):
        path = request.url.path
        if path.endswith("/quizzes"):
            return httpx.Response(403)
        if path.startswith("/api/v1/courses/40/"):
            return httpx.Response(200, json=[])
        if path == "/api/v1/planner/items":
            contexts = request.url.params.get_list("context_codes[]")
            planner_calls.append(contexts)
            if deny_batch and len(contexts) > 1:
                return httpx.Response(403)
            return httpx.Response(200, json=[
                {"course_id": ident, "plannable_type": "quiz", "plannable_id": 21,
                 "plannable": {"id": 21, "title": f"Practice {ident}", "quiz_type": "practice_quiz"},
                 "submissions": {"submitted": True}}
                for ident in (COURSE, "40", "99")  # Deliberately includes an unselected course.
            ])
        return mock_canvas(request)
    with client(handler) as api:
        result = api.post(URL, json=body(expectedAccountId=USER, courseIds=[COURSE, "40"]))
        assert result.status_code == 200, result.text
        items = result.json()["assignments"]
        assert any(item["id"] == f"{HOST}:{COURSE}:quiz:21" for item in items)
        assert any(item["id"] == f"{HOST}:40:quiz:21" for item in items)
        assert not any(item["courseId"] == "99" for item in items)
        assert planner_calls[0] == [f"course_{COURSE}", "course_40"]
        assert len(planner_calls) == (3 if deny_batch else 1)


def test_planner_expired_token_is_not_hidden_by_fallback():
    def handler(request):
        if request.url.path.endswith("/quizzes"):
            return httpx.Response(403)
        if request.url.path == "/api/v1/planner/items":
            return httpx.Response(401)
        return mock_canvas(request)

    with client(handler) as api:
        response = api.post(URL, json=sync_body())
        assert response.status_code == 401
        assert response.json()["code"] == "CANVAS_TOKEN_INVALID"


def remembered_config(key=None):
    from cryptography.fernet import Fernet
    return Settings("https://test.supabase.co",
                    cors_origins=("http://localhost:3000", "http://localhost:3001"),
                    canvas_personal_enabled=True,
                    canvas_connection_key=key or Fernet.generate_key().decode())


def test_remembered_connection_refreshes_new_items_without_token():
    from pace_api.canvas.routes import COOKIE
    posted = False

    def changing_canvas(request):
        response = mock_canvas(request)
        if posted and request.url.path == f"/api/v1/courses/{COURSE}/assignments":
            items = response.json()
            items.append({"id": 99, "name": "Newly posted homework", "description": "<p>New work</p>"})
            return httpx.Response(200, json=items)
        return response

    config = remembered_config()
    headers = {"Origin": "http://localhost:3000"}
    with client(changing_canvas, config) as api:
        discovery = api.post(URL, json=body(), headers=headers)
        assert "set-cookie" not in discovery.headers
        initial = api.post(URL, json=sync_body(remember=True), headers=headers)
        assert initial.status_code == 200
        assert len(initial.json()["assignments"]) == 6
        cookie = initial.headers["set-cookie"]
        assert "HttpOnly" in cookie and "SameSite=strict" in cookie
        assert "Max-Age=" in cookie and ("Path=" + URL) in cookie
        assert TOKEN not in cookie and TOKEN not in initial.text
        encrypted = api.cookies.get(COOKIE)

    # A new API replica can use the same encrypted cookie and server key.
    posted = True
    with client(changing_canvas, config) as api:
        api.cookies.set(COOKIE, encrypted)
        request = {"site": HOST, "expectedAccountId": USER, "courseIds": [COURSE], "refreshExisting": True}
        refreshed = api.post(URL, json=request, headers=headers)
        assert refreshed.status_code == 200, refreshed.text
        assert len(refreshed.json()["assignments"]) == 7
        assert any(item["title"] == "Newly posted homework" for item in refreshed.json()["assignments"])
        assert "set-cookie" not in refreshed.headers
        courses = api.post(URL, json={"site": HOST, "expectedAccountId": USER}, headers=headers)
        assert courses.status_code == 200
        assert [course["id"] for course in courses.json()["courses"]] == [COURSE, "40"]
        for origin in ("http://localhost:3001", "https://evil.example"):
            assert api.post(URL, json=request, headers={"Origin": origin}).status_code in (401, 403)
        assert api.post(URL, json=request).status_code == 401
        assert api.post(URL, json={**request, "expectedAccountId": "99"}, headers=headers).status_code == 401


def test_remembered_refresh_streams_validated_courses_and_finishes_without_duplicate_payload():
    headers = {"Origin": "http://localhost:3000"}
    with client(config=remembered_config()) as api:
        assert api.post(URL, json=sync_body(remember=True), headers=headers).status_code == 200
        response = api.post(URL, json={"site": HOST, "expectedAccountId": USER, "courseIds": [COURSE],
                                     "refreshExisting": True},
                            headers={**headers, "Accept": "application/x-ndjson"})
        assert response.status_code == 200
        assert response.headers["content-type"].startswith("application/x-ndjson")
        assert response.headers["cache-control"] == "no-store"
        assert TOKEN not in response.text
        events = [json.loads(line) for line in response.text.splitlines()]
        course, complete = events
        assert course["type"] == "course"
        assert course["courseId"] == COURSE
        assert course["completed"] == course["total"] == 1
        assert len(course["assignments"]) == 6
        assert complete["type"] == "complete"
        assert complete["count"] == 6
        assert complete["snapshot"]["assignments"] == []
        assert complete["snapshot"]["courseIds"] == [COURSE]


def test_stream_retains_completed_course_but_does_not_report_success_after_failure():
    headers = {"Origin": "http://localhost:3000"}
    fast_course_read = asyncio.Event()
    async def handler(request):
        path = request.url.path
        if path == "/api/v1/courses/40/assignments":
            await fast_course_read.wait()
            # Allow normalization and delivery of the first course.
            await asyncio.sleep(0.01)
            return httpx.Response(503)
        if path.startswith("/api/v1/courses/40/"):
            return httpx.Response(200, json=[])
        if path.endswith("/quizzes/21/submissions"):
            fast_course_read.set()
        return mock_canvas(request)
    with client(handler, remembered_config()) as api:
        assert api.post(URL, json=sync_body(remember=True), headers=headers).status_code == 200
        fast_course_read.clear()
        response = api.post(URL, json={"site": HOST, "expectedAccountId": USER, "courseIds": [COURSE, "40"],
                                     "refreshExisting": True},
                            headers={**headers, "Accept": "application/x-ndjson"})
        events = [json.loads(line) for line in response.text.splitlines()]
        assert [event["type"] for event in events] == ["course", "error"]
        assert events[0]["courseId"] == COURSE
        assert events[1]["status"] == 502


def test_stream_authorizes_account_before_returning_any_coursework():
    changed = False
    def handler(request):
        if changed and request.url.path == "/api/v1/users/self/profile":
            return httpx.Response(200, json={"id": 99, "name": "Other"})
        return mock_canvas(request)
    headers = {"Origin": "http://localhost:3000"}
    with client(handler, remembered_config()) as api:
        assert api.post(URL, json=sync_body(remember=True), headers=headers).status_code == 200
        changed = True
        response = api.post(URL, json={"site": HOST, "expectedAccountId": USER, "courseIds": [COURSE],
                                     "refreshExisting": True},
                            headers={**headers, "Accept": "application/x-ndjson"})
        events = [json.loads(line) for line in response.text.splitlines()]
        assert len(events) == 1 and events[0]["type"] == "error"
        assert events[0]["code"] == "CANVAS_ACCOUNT_MISMATCH"


def test_remembered_connection_disconnect_expire_and_invalid_cookie():
    from pace_api.canvas.routes import COOKIE
    config = remembered_config()
    headers = {"Origin": "http://localhost:3000"}
    request = {"site": HOST, "expectedAccountId": USER, "courseIds": [COURSE]}
    with client(config=config) as api:
        assert api.post(URL, json=sync_body(remember=True), headers=headers).status_code == 200
        assert api.post(URL, json=request, headers=headers).status_code == 200
        assert api.post(URL + "/disconnect").status_code == 403
        assert api.post(URL + "/disconnect", headers=headers).status_code == 200
        assert api.post(URL, json=request, headers=headers).json()["code"] == "CANVAS_RECONNECT_REQUIRED"
        api.cookies.set(COOKIE, "invalid")
        assert api.post(URL, json=request, headers=headers).status_code == 401
    with client(config=CONFIG) as api:
        for payload in (request, sync_body(remember=True)):
            unavailable = api.post(URL, json=payload, headers=headers)
            assert unavailable.status_code == 503
            assert unavailable.json()["code"] == "CANVAS_REMEMBER_UNAVAILABLE"


def test_saved_token_expiration_and_selected_courses_changes():
    expired = False

    def changing_canvas(request):
        if expired:
            return httpx.Response(401)
        return mock_canvas(request)

    headers = {"Origin": "http://localhost:3000"}
    with client(changing_canvas, remembered_config()) as api:
        assert api.post(URL, json=sync_body(remember=True), headers=headers).status_code == 200
        request = {"site": HOST, "expectedAccountId": USER, "courseIds": [COURSE, "99"], "refreshExisting": True}
        result = api.post(URL, json=request, headers=headers)
        assert result.status_code == 200
        assert result.json()["courseIds"] == [COURSE, "99"]
        assert len(result.json()["courses"]) == 2
        assert len(result.json()["assignments"]) == 6
        assert result.json()["warnings"]
        assert api.post(URL, json={**request, "refreshExisting": False}, headers=headers).status_code == 409
        expired = True
        result = api.post(URL, json=request, headers=headers)
        assert result.status_code == 401
        assert result.json()["code"] == "CANVAS_TOKEN_INVALID"
