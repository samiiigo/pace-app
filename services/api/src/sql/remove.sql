DELETE FROM pace_sync.items WHERE connection_id = $1 AND owner_id = $2 AND source_id = ANY($3)
