SELECT to_jsonb(record) FROM (
    SELECT id, connection_id, state, requested_at, started_at, finished_at, error_code FROM pace_sync.jobs WHERE id = $1 AND owner_id = $2
) record
