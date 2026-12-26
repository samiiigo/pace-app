UPDATE pace_sync.connections SET snapshot_revision = snapshot_revision + 1,
    courses = $1::jsonb, warnings = $2::jsonb, last_synced_at = now(),
    next_sync_at = now() + ($3::double precision * interval '1 second')
WHERE id = $4 AND owner_id = $5
