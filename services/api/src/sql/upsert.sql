INSERT INTO pace_sync.items(connection_id, owner_id, source_id, course_id, payload, content_hash)
SELECT $1, $2, x->>'id', x->>'course', x->'payload', x->>'hash'
FROM jsonb_array_elements($3::jsonb) x
ON CONFLICT (connection_id, source_id) DO UPDATE
SET course_id = excluded.course_id, payload = excluded.payload, content_hash = excluded.content_hash,
    updated_at = now()
WHERE pace_sync.items.content_hash IS DISTINCT FROM excluded.content_hash
