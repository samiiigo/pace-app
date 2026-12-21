"""Opt-in integration test against an EMPTY, migrated disposable Supabase database.

Never run this test against a shared, production, or personal-data database.
"""
import asyncio
import os
from uuid import uuid4

import pytest

from pace_api.canvas.routes import CanvasSnapshot
from pace_api.sync.models import HiddenConnection, StalePage
from pace_api.sync.store import PostgresSyncStore


DSN = os.environ.get("PACE_SYNC_TEST_DSN")
pytestmark = pytest.mark.skipif(
    not DSN or os.environ.get("PACE_SYNC_TEST_ALLOW_MUTATION") != "1",
    reason="requires explicit opt-in and an empty disposable migrated database",
)


def test_durable_queue_fencing_cache_and_tenant_isolation():
    psycopg = pytest.importorskip("psycopg")
    from psycopg.rows import dict_row
    from psycopg_pool import AsyncConnectionPool

    async def exercise():
        async with await psycopg.AsyncConnection.connect(DSN, autocommit=True) as admin:
            count = await (await admin.execute("SELECT count(*) FROM pace_sync.connections")).fetchone()
            assert count[0] == 0, "Refusing to mutate a database that already contains Canvas connections"
            owner, other, connection = uuid4(), uuid4(), uuid4()

            async def role_pool(role):
                async def configure(conn):
                    # Fixed role names, test-only administrative connection.
                    await conn.execute("SET ROLE " + role)
                    await conn.commit()
                pool = AsyncConnectionPool(
                    DSN, min_size=0, max_size=4, open=False, configure=configure,
                    kwargs={"row_factory": dict_row, "prepare_threshold": None},
                )
                await pool.open()
                return pool

            api_pool = await role_pool("pace_sync_api")
            worker_pool = await role_pool("pace_sync_worker")
            api, worker = PostgresSyncStore(api_pool), PostgresSyncStore(worker_pool)
            try:
                await admin.execute("INSERT INTO auth.users(id) VALUES (%s), (%s)", (owner, other))
                await admin.execute("""
                    INSERT INTO pace_sync.connections(id, owner_id, host, account_id, course_ids)
                    VALUES (%s, %s, 'canvas.txstate.edu', '42', ARRAY['1'])
                """, (connection, owner))
                await admin.execute("""
                    INSERT INTO pace_sync.grants(connection_id, owner_id, access_ciphertext, expires_at)
                    VALUES (%s, %s, 'test-only-ciphertext', now() + interval '1 hour')
                """, (connection, owner))

                # Dispatcher and concurrent API replicas agree on one durable job.
                assert await worker.enqueue_due() == 1
                jobs = await asyncio.gather(*(api.enqueue(owner, connection) for _ in range(4)))
                assert len({job.id for job in jobs}) == 1
                assert await api.connections(other) == []
                with pytest.raises(HiddenConnection):
                    await api.operation(other, jobs[0].id)
                with pytest.raises(psycopg.errors.InsufficientPrivilege):
                    async with api.owner_transaction(owner) as conn:
                        await conn.execute("SELECT access_ciphertext FROM pace_sync.grants")

                claimed = await asyncio.gather(worker.claim(), worker.claim())
                assert sum(claim is not None for claim in claimed) == 1
                old = next(claim for claim in claimed if claim)
                assert (await worker.grant(old)).access_ciphertext == "test-only-ciphertext"
                # Simulate a terminated worker, then reclaim with a fresh lease.
                await admin.execute("UPDATE pace_sync.jobs SET lease_until = now() - interval '1 second' WHERE id = %s", (old.id,))
                new = await worker.claim()
                assert new.id == old.id and new.lease_token != old.lease_token
                snapshot = CanvasSnapshot(
                    host=old.host, accountId=old.account_id, accountName="Test",
                    courseIds=["1"], importedAt="2026-12-20T00:00:00Z",
                    courses=[{"id": "1", "name": "Test", "code": "TEST"}],
                    warnings=[], assignments=[
                        {"id": source, "sourceIds": [source], "title": source, "course": "Test",
                         "courseId": "1", "dueAt": None, "url": "https://canvas.txstate.edu",
                         "kind": "assignment", "instructions": "Test", "submitted": False,
                         "submissionStatus": "not_submitted"}
                        for source in ["a", "b"]
                    ],
                )
                assert not await worker.complete(old, snapshot)
                assert await worker.complete(new, snapshot)
                assert (await api.operation(owner, new.id)).state == "succeeded"
                first = await api.coursework(owner, connection, 1, None, None)
                assert first.next_cursor == "a" and first.items[0].id == "a"
                second = await api.coursework(owner, connection, 1, first.next_cursor, first.connection.snapshot_revision)
                assert second.items[0].id == "b" and second.next_cursor is None
                with pytest.raises(StalePage):
                    await api.coursework(owner, connection, 1, first.next_cursor, 0)
                with pytest.raises(HiddenConnection):
                    await api.coursework(other, connection, 1, None, None)
            finally:
                await api_pool.close()
                await worker_pool.close()
                await admin.execute("DELETE FROM auth.users WHERE id IN (%s, %s)", (owner, other))

    asyncio.run(exercise())
