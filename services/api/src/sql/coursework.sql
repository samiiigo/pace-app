SELECT to_jsonb(record) FROM (
    SELECT id, host, account_id, course_ids, state, snapshot_revision, last_synced_at, courses, warnings, coalesce((
        SELECT jsonb_agg(page.payload ORDER BY page.source_id) FROM (
            SELECT i.payload, i.source_id FROM pace_sync.items i
            WHERE i.connection_id = c.id AND i.owner_id = c.owner_id
                AND i.course_id = ANY(c.course_ids)
                AND ($1::text IS NULL OR i.source_id > $2)
            ORDER BY i.source_id LIMIT $3
        ) AS page
    ), '[]'::jsonb) AS items
    FROM pace_sync.connections c WHERE c.id = $4 AND c.owner_id = $5
) record
