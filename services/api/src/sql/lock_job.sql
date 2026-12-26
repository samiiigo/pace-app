SELECT requested_at, started_at FROM pace_sync.jobs
WHERE id = $1 AND connection_id = $2 AND owner_id = $3 AND generation = $4
    AND lease_token = $5 AND state = 'running' AND lease_until > clock_timestamp()
FOR UPDATE
