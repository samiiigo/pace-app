WITH expired AS (
    SELECT j.id, (c.state <> 'active' OR c.generation <> j.generation) AS obsolete
    FROM pace_sync.jobs j JOIN pace_sync.connections c ON c.id = j.connection_id
    WHERE j.state IN ('queued','running')
      AND (c.state <> 'active' OR c.generation <> j.generation
        OR (j.state = 'running' AND j.lease_until <= now() AND j.attempts >= $1))
    ORDER BY j.id LIMIT 100 FOR UPDATE OF j SKIP LOCKED
)
UPDATE pace_sync.jobs j SET state = CASE WHEN e.obsolete THEN 'canceled' ELSE 'failed' END,
    error_code = CASE WHEN e.obsolete THEN 'CONNECTION_CHANGED' ELSE 'LEASE_EXHAUSTED' END,
    finished_at = now(), lease_token = NULL, lease_until = NULL
FROM expired e WHERE j.id = e.id
