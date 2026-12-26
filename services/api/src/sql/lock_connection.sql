SELECT generation, state FROM pace_sync.connections WHERE id = $1 AND owner_id = $2 FOR UPDATE
