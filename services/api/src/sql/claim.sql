WITH candidate AS (
    SELECT j.id FROM pace_sync.jobs j JOIN pace_sync.connections c ON c.id = j.connection_id
    WHERE c.state = 'active' AND c.generation = j.generation AND j.attempts < $1
      AND ((j.state = 'queued' AND j.available_at <= now()) OR
           (j.state = 'running' AND j.lease_until <= now()))
    ORDER BY j.available_at, j.id
    LIMIT 1 FOR UPDATE OF j SKIP LOCKED
)
UPDATE pace_sync.jobs j SET state = 'running', attempts = j.attempts + 1,
    started_at = clock_timestamp(), lease_token = $2,
    lease_until = clock_timestamp() + ($3::double precision * interval '1 second'), error_code = NULL
FROM candidate x, pace_sync.connections c
WHERE j.id = x.id AND c.id = j.connection_id
RETURNING j.id, j.connection_id, j.owner_id, j.generation, j.lease_token, j.attempts,
    c.host, c.account_id, c.course_ids
