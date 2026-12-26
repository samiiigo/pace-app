UPDATE pace_sync.jobs SET state = $1, lease_token = NULL, lease_until = NULL, error_code = $2,
    available_at = now() + ($3::double precision * interval '1 second'),
    finished_at = CASE WHEN $4 THEN NULL ELSE now() END
WHERE id = $5
