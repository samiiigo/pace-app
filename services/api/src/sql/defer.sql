UPDATE pace_sync.connections SET state = CASE WHEN $1 THEN 'reconnect' ELSE state END,
    next_sync_at = now() + ($2::double precision * interval '1 second') WHERE id = $3 AND owner_id = $4
