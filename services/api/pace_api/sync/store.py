"""Postgres-backed queue and source cache. No in-process locks or session affinity."""
from contextlib import asynccontextmanager
import hashlib
import json
from uuid import UUID, uuid4

from ..canvas.routes import CanvasSnapshot
from .models import Claim, Connection, CourseworkPage, Grant, HiddenConnection, InactiveConnection, Operation, StalePage

MAX_ATTEMPTS = 5
LEASE_SECONDS = 180  # Greater than the worker's bounded 120-second Canvas request.
SYNC_INTERVAL = 900
CONNECTION_COLUMNS = "id, host, account_id, course_ids, state, snapshot_revision, last_synced_at"
OPERATION_COLUMNS = "id, connection_id, state, requested_at, started_at, finished_at, error_code"


def merge_source_items(existing: list[dict], incoming: list[dict]) -> tuple[list[dict], list[str]]:
    """Keep stable identities across Canvas quiz/assignment aliases; never delete absent items."""
    records = {item["id"]: item for item in existing}
    aliases = {alias: item["id"] for item in existing for alias in [item["id"], *item["sourceIds"]]}
    changed = {}
    duplicates = set()
    for item in incoming:
        sources = list(dict.fromkeys([item["id"], *item["sourceIds"]]))
        matches = list(dict.fromkeys(aliases[alias] for alias in sources if alias in aliases))
        canonical = item["id"] if item["id"] in records else next(iter(matches), item["id"])
        for match in matches:
            previous = records.get(match)
            if previous:
                sources.extend([match, *previous["sourceIds"]])
                if match != canonical:
                    duplicates.add(match)
                    records.pop(match, None)
                    changed.pop(match, None)
        # Preserve previously available instructions when Canvas omits them.
        retained_instructions = records.get(canonical, {}).get("instructions")
        merged = {**item, "id": canonical, "sourceIds": sorted(set(sources + [canonical]))}
        if merged.get("instructions") is None and retained_instructions is not None:
            merged["instructions"] = retained_instructions
        for source in merged["sourceIds"]:
            aliases[source] = canonical
        records[canonical] = merged
        changed[canonical] = merged
        duplicates.discard(canonical)
    return list(changed.values()), sorted(duplicates)


class PostgresSyncStore:
    def __init__(self, pool):
        self.pool = pool

    @classmethod
    @asynccontextmanager
    async def connect(cls, dsn: str, max_size: int):
        # Optional production dependency; importing the personal preview never
        # requires psycopg or a database connection.
        from psycopg.rows import dict_row
        from psycopg_pool import AsyncConnectionPool

        pool = AsyncConnectionPool(
            conninfo=dsn, min_size=0, max_size=max_size, open=False, timeout=5,
            kwargs={"row_factory": dict_row, "prepare_threshold": None},
        )
        await pool.open()
        try:
            yield cls(pool)
        finally:
            await pool.close()

    async def ready(self) -> None:
        async with self.pool.connection() as conn:
            await conn.execute("SELECT 1 FROM pace_sync.connections LIMIT 1")

    @asynccontextmanager
    async def owner_transaction(self, owner: UUID):
        async with self.pool.connection() as conn:
            # Transaction-local setting is safe with transaction pooling and is
            # derived only from the verified JWT, never request body parameters.
            await conn.execute("SELECT set_config('pace.owner_id', %s, true)", (str(owner),))
            yield conn

    async def connections(self, owner: UUID) -> list[Connection]:
        async with self.owner_transaction(owner) as conn:
            rows = await (await conn.execute(f"""
                SELECT {CONNECTION_COLUMNS} FROM pace_sync.connections
                WHERE owner_id = %s ORDER BY id
            """, (owner,))).fetchall()
        return [Connection.model_validate(row) for row in rows]

    async def enqueue(self, owner: UUID, connection: UUID) -> Operation:
        async with self.owner_transaction(owner) as conn:
            found = await (await conn.execute("""
                SELECT state, generation FROM pace_sync.connections WHERE id = %s AND owner_id = %s
            """, (connection, owner))).fetchone()
            if not found:
                raise HiddenConnection()
            if found["state"] != "active":
                raise InactiveConnection()
            row = await (await conn.execute(f"""
                INSERT INTO pace_sync.jobs(id, connection_id, owner_id, generation, requested_at)
                SELECT %s, id, owner_id, generation, clock_timestamp()
                FROM pace_sync.connections WHERE id = %s AND owner_id = %s AND state = 'active'
                ON CONFLICT (connection_id) WHERE state IN ('queued', 'running')
                DO UPDATE SET requested_at = greatest(pace_sync.jobs.requested_at, excluded.requested_at)
                WHERE pace_sync.jobs.generation = excluded.generation
                RETURNING {OPERATION_COLUMNS}
            """, (uuid4(), connection, owner))).fetchone()
            if row is None:
                raise InactiveConnection()
            return Operation.model_validate(row)

    async def operation(self, owner: UUID, operation: UUID) -> Operation:
        async with self.owner_transaction(owner) as conn:
            row = await (await conn.execute(f"""
                SELECT {OPERATION_COLUMNS} FROM pace_sync.jobs WHERE id = %s AND owner_id = %s
            """, (operation, owner))).fetchone()
        if not row:
            raise HiddenConnection()
        return Operation.model_validate(row)

    async def coursework(self, owner: UUID, connection: UUID, limit: int,
                         after: str | None, revision: int | None) -> CourseworkPage:
        async with self.owner_transaction(owner) as conn:
            # A single statement reads metadata and rows from the same MVCC snapshot.
            row = await (await conn.execute(f"""
                SELECT {CONNECTION_COLUMNS}, courses, warnings, coalesce((
                    SELECT jsonb_agg(page.payload ORDER BY page.source_id) FROM (
                        SELECT i.payload, i.source_id FROM pace_sync.items i
                        WHERE i.connection_id = c.id AND i.owner_id = c.owner_id
                            AND i.course_id = ANY(c.course_ids)
                            AND (%s::text IS NULL OR i.source_id > %s)
                        ORDER BY i.source_id LIMIT %s
                    ) AS page
                ), '[]'::jsonb) AS items
                FROM pace_sync.connections c WHERE c.id = %s AND c.owner_id = %s
            """, (after, after, limit + 1, connection, owner))).fetchone()
        if not row:
            raise HiddenConnection()
        if revision is not None and row["snapshot_revision"] != revision:
            raise StalePage()
        values = row["items"]
        return CourseworkPage(connection=Connection.model_validate(row), courses=row["courses"], warnings=row["warnings"],
                              items=values[:limit], next_cursor=values[limit - 1]["id"] if len(values) > limit else None)

    async def enqueue_due(self) -> int:
        async with self.pool.connection() as conn:
            cursor = await conn.execute("""
                INSERT INTO pace_sync.jobs(connection_id, owner_id, generation)
                SELECT c.id, c.owner_id, c.generation
                FROM pace_sync.connections c JOIN pace_sync.grants g ON g.connection_id = c.id
                WHERE c.state = 'active' AND c.next_sync_at <= now()
                  AND NOT EXISTS (SELECT 1 FROM pace_sync.jobs j WHERE j.connection_id = c.id
                      AND (j.state IN ('queued', 'running') OR
                           (j.state = 'failed' AND j.finished_at > now() - interval '15 minutes')))
                ORDER BY c.next_sync_at, c.id LIMIT 100
                ON CONFLICT (connection_id) WHERE state IN ('queued', 'running') DO NOTHING
            """)
            return cursor.rowcount

    async def claim(self) -> Claim | None:
        async with self.pool.connection() as conn:
            # Bounded cleanup of obsolete or exhausted abandoned leases.
            await conn.execute("""
                WITH expired AS (
                    SELECT j.id, (c.state <> 'active' OR c.generation <> j.generation) AS obsolete
                    FROM pace_sync.jobs j JOIN pace_sync.connections c ON c.id = j.connection_id
                    WHERE j.state IN ('queued','running')
                      AND (c.state <> 'active' OR c.generation <> j.generation
                        OR (j.state = 'running' AND j.lease_until <= now() AND j.attempts >= %s))
                    ORDER BY j.id LIMIT 100 FOR UPDATE OF j SKIP LOCKED
                )
                UPDATE pace_sync.jobs j SET state = CASE WHEN e.obsolete THEN 'canceled' ELSE 'failed' END,
                    error_code = CASE WHEN e.obsolete THEN 'CONNECTION_CHANGED' ELSE 'LEASE_EXHAUSTED' END,
                    finished_at = now(), lease_token = NULL, lease_until = NULL
                FROM expired e WHERE j.id = e.id
            """, (MAX_ATTEMPTS,))
            row = await (await conn.execute("""
                WITH candidate AS (
                    SELECT j.id FROM pace_sync.jobs j JOIN pace_sync.connections c ON c.id = j.connection_id
                    WHERE c.state = 'active' AND c.generation = j.generation AND j.attempts < %s
                      AND ((j.state = 'queued' AND j.available_at <= now()) OR
                           (j.state = 'running' AND j.lease_until <= now()))
                    ORDER BY j.available_at, j.id
                    LIMIT 1 FOR UPDATE OF j SKIP LOCKED
                )
                UPDATE pace_sync.jobs j SET state = 'running', attempts = j.attempts + 1,
                    started_at = clock_timestamp(), lease_token = %s,
                    lease_until = clock_timestamp() + (%s * interval '1 second'), error_code = NULL
                FROM candidate x, pace_sync.connections c
                WHERE j.id = x.id AND c.id = j.connection_id
                RETURNING j.id, j.connection_id, j.owner_id, j.generation, j.lease_token, j.attempts,
                    c.host, c.account_id, c.course_ids
            """, (MAX_ATTEMPTS, uuid4(), LEASE_SECONDS))).fetchone()
        return Claim.model_validate(row) if row else None

    async def grant(self, claim: Claim) -> Grant | None:
        async with self.pool.connection() as conn:
            row = await (await conn.execute("""
                SELECT g.access_ciphertext, g.expires_at FROM pace_sync.grants g
                JOIN pace_sync.jobs j ON j.connection_id = g.connection_id AND j.owner_id = g.owner_id
                JOIN pace_sync.connections c ON c.id = g.connection_id
                WHERE j.id = %s AND j.lease_token = %s AND j.state = 'running'
                   AND j.lease_until > clock_timestamp() AND c.state = 'active' AND c.generation = j.generation
                   AND j.owner_id = %s
            """, (claim.id, claim.lease_token, claim.owner_id))).fetchone()
        return Grant.model_validate(row) if row else None

    async def _lock_claim(self, conn, claim: Claim):
        # Always acquire the connection row before the job row. Future OAuth
        # changes must use the same lock order and increment generation.
        connection = await (await conn.execute("""
            SELECT generation, state FROM pace_sync.connections WHERE id = %s AND owner_id = %s FOR UPDATE
        """, (claim.connection_id, claim.owner_id))).fetchone()
        if not connection or connection["generation"] != claim.generation or connection["state"] != "active":
            return None
        return await (await conn.execute("""
            SELECT requested_at, started_at FROM pace_sync.jobs
            WHERE id = %s AND connection_id = %s AND owner_id = %s AND generation = %s
                AND lease_token = %s AND state = 'running' AND lease_until > clock_timestamp()
            FOR UPDATE
        """, (claim.id, claim.connection_id, claim.owner_id, claim.generation, claim.lease_token))).fetchone()

    async def complete(self, claim: Claim, snapshot: CanvasSnapshot) -> bool:
        if (snapshot.host != claim.host or snapshot.accountId != claim.account_id
                or set(snapshot.courseIds) != set(claim.course_ids)
                or any(item.courseId not in claim.course_ids for item in snapshot.assignments)):
            raise ValueError("Snapshot does not match its connection")
        async with self.pool.connection() as conn:
            job = await self._lock_claim(conn, claim)
            if not job:
                return False
            previous = await (await conn.execute("""
                SELECT payload FROM pace_sync.items WHERE connection_id = %s AND owner_id = %s
            """, (claim.connection_id, claim.owner_id))).fetchall()
            items, duplicates = merge_source_items(
                [row["payload"] for row in previous], [item.model_dump(mode="json") for item in snapshot.assignments],
            )
            if duplicates:
                # Only confirmed aliases can be consolidated. Missing upstream
                # records are retained, never deleted on partial access loss.
                await conn.execute("""
                    DELETE FROM pace_sync.items WHERE connection_id = %s AND owner_id = %s AND source_id = ANY(%s)
                """, (claim.connection_id, claim.owner_id, duplicates))
            if items:
                serialized = [{"id": item["id"], "course": item["courseId"], "payload": item,
                               "hash": hashlib.sha256(json.dumps(item, sort_keys=True, separators=(",", ":")).encode()).hexdigest()}
                              for item in items]
                await conn.execute("""
                    INSERT INTO pace_sync.items(connection_id, owner_id, source_id, course_id, payload, content_hash)
                    SELECT %s, %s, x->>'id', x->>'course', x->'payload', x->>'hash'
                    FROM jsonb_array_elements(%s::jsonb) x
                    ON CONFLICT (connection_id, source_id) DO UPDATE
                    SET course_id = excluded.course_id, payload = excluded.payload, content_hash = excluded.content_hash,
                        updated_at = now()
                    WHERE pace_sync.items.content_hash IS DISTINCT FROM excluded.content_hash
                """, (claim.connection_id, claim.owner_id, json.dumps(serialized)))
            await conn.execute("""
                UPDATE pace_sync.connections SET snapshot_revision = snapshot_revision + 1,
                    courses = %s::jsonb, warnings = %s::jsonb, last_synced_at = now(),
                    next_sync_at = now() + (%s * interval '1 second')
                WHERE id = %s AND owner_id = %s
            """, (json.dumps([c.model_dump(mode="json") for c in snapshot.courses]),
                  json.dumps(snapshot.warnings), SYNC_INTERVAL, claim.connection_id, claim.owner_id))
            # A request made after this check began needs a subsequent check.
            # Reuse the operation ID so polling clients see the follow-up too.
            followup = job["requested_at"] > job["started_at"]
            await conn.execute("""
                UPDATE pace_sync.jobs SET state = %s, lease_token = NULL, lease_until = NULL, error_code = NULL,
                    attempts = CASE WHEN %s THEN 0 ELSE attempts END,
                    available_at = now(), finished_at = CASE WHEN %s THEN NULL ELSE now() END
                WHERE id = %s
            """, ("queued" if followup else "succeeded", followup, followup, claim.id))
            return True

    async def fail(self, claim: Claim, code: str, retry_seconds: int | None, reconnect: bool) -> bool:
        async with self.pool.connection() as conn:
            if not await self._lock_claim(conn, claim):
                return False
            retry = not reconnect and retry_seconds is not None and claim.attempts < MAX_ATTEMPTS
            await conn.execute("""
                UPDATE pace_sync.jobs SET state = %s, lease_token = NULL, lease_until = NULL, error_code = %s,
                    available_at = now() + (%s * interval '1 second'),
                    finished_at = CASE WHEN %s THEN NULL ELSE now() END
                WHERE id = %s
            """, ("queued" if retry else "failed", code, retry_seconds or 0, retry, claim.id))
            if not retry:
                await conn.execute("""
                    UPDATE pace_sync.connections SET state = CASE WHEN %s THEN 'reconnect' ELSE state END,
                        next_sync_at = now() + (%s * interval '1 second') WHERE id = %s AND owner_id = %s
                """, (reconnect, SYNC_INTERVAL, claim.connection_id, claim.owner_id))
            return True
