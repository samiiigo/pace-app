UPDATE pace_sync.jobs SET state = $1, lease_token = NULL, lease_until = NULL, error_code = NULL,
    attempts = CASE WHEN $2 THEN 0 ELSE attempts END,
    available_at = now(), finished_at = CASE WHEN $3 THEN NULL ELSE now() END
WHERE id = $4
