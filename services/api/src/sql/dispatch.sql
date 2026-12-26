INSERT INTO pace_sync.jobs(connection_id, owner_id, generation)
SELECT c.id, c.owner_id, c.generation
FROM pace_sync.connections c JOIN pace_sync.grants g ON g.connection_id = c.id
WHERE c.state = 'active' AND c.next_sync_at <= now()
  AND NOT EXISTS (SELECT 1 FROM pace_sync.jobs j WHERE j.connection_id = c.id
      AND (j.state IN ('queued', 'running') OR
           (j.state = 'failed' AND j.finished_at > now() - interval '15 minutes')))
ORDER BY c.next_sync_at, c.id LIMIT 100
ON CONFLICT (connection_id) WHERE state IN ('queued', 'running') DO NOTHING
