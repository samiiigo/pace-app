WITH changed AS (
    INSERT INTO pace_sync.jobs(id, connection_id, owner_id, generation, requested_at)
    SELECT $1, id, owner_id, generation, clock_timestamp()
    FROM pace_sync.connections WHERE id = $2 AND owner_id = $3 AND state = 'active'
    ON CONFLICT (connection_id) WHERE state IN ('queued', 'running')
    DO UPDATE SET requested_at = greatest(pace_sync.jobs.requested_at, excluded.requested_at)
    WHERE pace_sync.jobs.generation = excluded.generation
    RETURNING id, connection_id, state, requested_at, started_at, finished_at, error_code
) SELECT to_jsonb(changed) FROM changed
