"""Synthetic account-sync API and worker tests; no external service access."""
import asyncio
from datetime import datetime, timedelta, timezone
from uuid import UUID, uuid4

import httpx
import pytest
from cryptography.fernet import Fernet
from fastapi.testclient import TestClient

from pace_api.canvas.domain import CanvasError
from pace_api.config import Settings
from pace_api.main import create_app
from pace_api.sync.models import Claim, Connection, CourseworkPage, Grant, HiddenConnection, InactiveConnection, Operation, StalePage
from pace_api.sync.store import merge_source_items
from pace_api.sync.worker import CanvasFetcher, process_claim, work_loop, scheduler_loop
from test_auth import SETTINGS, USER_ID, PUBLIC_JWK, auth, token
from test_canvas import HOST, COURSE, USER, mock_canvas, TOKEN

OWNER = UUID(USER_ID)
CONNECTION = uuid4()
JOB = uuid4()
NOW = datetime.now(timezone.utc)
CONNECTION_DATA = Connection(id=CONNECTION, host=HOST, account_id=USER, course_ids=[COURSE],
                             state="active", snapshot_revision=1, last_synced_at=NOW)
OPERATION_DATA = Operation(id=JOB, connection_id=CONNECTION, state="queued", requested_at=NOW)
CLAIM = Claim(id=JOB, connection_id=CONNECTION, owner_id=OWNER, generation=1,
              lease_token=uuid4(), attempts=1, host=HOST, account_id=USER, course_ids=[COURSE])


class FakeStore:
    def __init__(self):
        self.calls = []
        self.claims = [CLAIM]
        self.encrypted_grant = None
        self.reconnect = False

    def _owner(self, owner, connection):
        if owner != OWNER or connection != CONNECTION:
            raise HiddenConnection()

    async def connections(self, owner):
        return [CONNECTION_DATA] if owner == OWNER else []

    async def enqueue(self, owner, connection):
        self._owner(owner, connection)
        if self.reconnect:
            raise InactiveConnection()
        self.calls.append(("enqueue", owner))
        return OPERATION_DATA

    async def operation(self, owner, operation):
        if owner != OWNER or operation != JOB:
            raise HiddenConnection()
        return OPERATION_DATA

    async def coursework(self, owner, connection, limit, after, revision):
        self._owner(owner, connection)
        if revision is not None and revision != CONNECTION_DATA.snapshot_revision:
            raise StalePage()
        self.calls.append(("cached", limit, after, revision))
        return CourseworkPage(connection=CONNECTION_DATA, courses=[], warnings=[], items=[])

    async def claim(self):
        return self.claims.pop(0) if self.claims else None

    async def enqueue_due(self):
        self.calls.append(("scheduled",))
        return 1

    async def grant(self, claim):
        return self.encrypted_grant

    async def complete(self, claim, snapshot):
        self.calls.append(("complete", claim.lease_token, snapshot))
        return True

    async def fail(self, claim, code, retry_seconds, reconnect):
        self.calls.append(("fail", code, retry_seconds, reconnect))
        return True


def test_account_endpoints_require_auth_and_hide_other_owners():
    fake = FakeStore()
    def auth_only(request):
        assert str(request.url) == SETTINGS.issuer + "/.well-known/jwks.json"
        return httpx.Response(200, json={"keys": [PUBLIC_JWK]})

    with TestClient(create_app(SETTINGS, httpx.MockTransport(auth_only), sync_store=fake)) as api:
        assert api.get("/v1/connections").status_code == 401
        own = auth(token())
        other = auth(token({"sub": str(uuid4())}))
        assert api.get("/v1/connections", headers=own).json()[0]["id"] == str(CONNECTION)
        assert api.get("/v1/connections", headers=other).json() == []
        path = f"/v1/connections/{CONNECTION}/sync"
        for _ in range(2):
            response = api.post(path, headers=own)
            assert response.status_code == 202 and response.json()["id"] == str(JOB)
            assert response.headers["location"] == f"/v1/operations/{JOB}"
        assert api.post(path, headers=other).status_code == 404
        assert api.get(f"/v1/operations/{JOB}", headers=other).status_code == 404
        assert api.get(f"/v1/operations/{JOB}", headers=own).status_code == 200
        page = f"/v1/connections/{CONNECTION}/coursework"
        response = api.get(page, headers=own)
        assert response.status_code == 200 and response.headers["cache-control"] == "no-store"
        assert response.json()["connection"]["snapshot_revision"] == 1
        assert api.get(page, headers=other).status_code == 404
        assert api.get(page + "?after=source", headers=own).status_code == 422
        assert api.get(page + "?revision=99", headers=own).status_code == 409
        fake.reconnect = True
        assert api.post(path, headers=own).status_code == 409


def test_disabled_account_sync_does_not_affect_preview():
    def auth_only(request):
        return httpx.Response(200, json={"keys": [PUBLIC_JWK]})
    with TestClient(create_app(SETTINGS, httpx.MockTransport(auth_only))) as api:
        assert api.get("/v1/connections", headers=auth(token())).status_code == 503
        assert api.get("/health/ready").status_code == 200


def test_worker_runs_existing_canvas_adapter_and_commits_only_claimed_job():
    key = Fernet.generate_key()
    config = Settings("https://test.supabase.co", sync_credential_key=key.decode())
    fake = FakeStore()
    fake.encrypted_grant = Grant(access_ciphertext=Fernet(key).encrypt(TOKEN.encode()).decode(),
                                 expires_at=NOW + timedelta(hours=1))
    fetch = CanvasFetcher(fake, config, httpx.MockTransport(mock_canvas))

    async def exercise():
        await work_loop(fake, fetch, once=True)
        await scheduler_loop(fake, once=True)

    asyncio.run(exercise())
    event = fake.calls[0]
    assert event[0] == "complete" and event[1] == CLAIM.lease_token
    assert len(event[2].assignments) == 6 and event[2].accountId == USER
    assert fake.calls[1] == ("scheduled",)
    assert TOKEN not in event[2].model_dump_json()


@pytest.mark.parametrize("error,code,reconnect", [
    (CanvasError("throttled", 429, "CANVAS_RATE_LIMIT", 60), "CANVAS_RATE_LIMIT", False),
    (CanvasError("revoked", 401, "CANVAS_TOKEN_INVALID"), "CANVAS_TOKEN_INVALID", True),
    (asyncio.TimeoutError(), "CANVAS_TIMEOUT", False),
])
def test_worker_records_retries_and_reconnect_without_losing_cache(error, code, reconnect):
    fake = FakeStore()
    async def fetch(_):
        raise error
    assert asyncio.run(process_claim(fake, CLAIM, fetch))
    action, actual_code, retry, actual_reconnect = fake.calls[0]
    assert (action, actual_code, actual_reconnect) == ("fail", code, reconnect)
    if reconnect:
        assert retry is None
    else:
        assert retry >= (60 if code == "CANVAS_RATE_LIMIT" else 1)


def test_worker_never_uses_personal_token_when_oauth_grant_is_missing():
    fake = FakeStore()
    config = Settings("https://test.supabase.co", sync_credential_key=Fernet.generate_key().decode())
    fetch = CanvasFetcher(fake, config, httpx.MockTransport(lambda _: pytest.fail("Unexpected upstream request")))
    assert asyncio.run(process_claim(fake, CLAIM, fetch))
    assert fake.calls[0] == ("fail", "OAUTH_GRANT_REQUIRED", None, True)


def test_source_aliases_preserve_stable_id_and_keep_missing_items():
    existing = [{"id": "old-quiz", "sourceIds": ["old-quiz"], "instructions": "saved"},
                {"id": "untouched", "sourceIds": ["untouched"]}]
    incoming = [{"id": "assignment", "sourceIds": ["assignment", "old-quiz"], "instructions": None}]
    updates, duplicates = merge_source_items(existing, incoming)
    assert updates == [{"id": "old-quiz", "sourceIds": ["assignment", "old-quiz"], "instructions": "saved"}]
    assert duplicates == []
    assert merge_source_items(existing, []) == ([], [])
