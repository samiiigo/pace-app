SELECT to_jsonb(record) FROM (
    SELECT id, host, account_id, course_ids, state, snapshot_revision, last_synced_at FROM pace_sync.connections
    WHERE owner_id = $1 ORDER BY id
) record
