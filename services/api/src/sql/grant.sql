SELECT g.access_ciphertext, g.expires_at FROM pace_sync.grants g
JOIN pace_sync.jobs j ON j.connection_id = g.connection_id AND j.owner_id = g.owner_id
JOIN pace_sync.connections c ON c.id = g.connection_id
WHERE j.id = $1 AND j.lease_token = $2 AND j.state = 'running'
   AND j.lease_until > clock_timestamp() AND c.state = 'active' AND c.generation = j.generation
   AND j.owner_id = $3
