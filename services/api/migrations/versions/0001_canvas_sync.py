"""Account-owned coursework, encrypted grants and leased Canvas sync jobs."""

from alembic import op

revision = "0001_canvas_sync"
down_revision = None
branch_labels = None
depends_on = None


def upgrade():
    # These roles are deliberately NOLOGIN. Provision separate, restricted login
    # roles externally, and grant only the corresponding group role.
    op.execute("""
        REVOKE ALL ON public.pace_sync_alembic_version FROM PUBLIC, anon, authenticated;
        ALTER TABLE public.pace_sync_alembic_version ENABLE ROW LEVEL SECURITY;
        CREATE ROLE pace_sync_api NOLOGIN;
        CREATE ROLE pace_sync_worker NOLOGIN;
        CREATE SCHEMA pace_sync;
        REVOKE ALL ON SCHEMA pace_sync FROM PUBLIC, anon, authenticated;
        GRANT USAGE ON SCHEMA pace_sync TO pace_sync_api, pace_sync_worker;

        CREATE TABLE pace_sync.connections (
            id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
            owner_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
            host text NOT NULL,
            account_id text NOT NULL,
            course_ids text[] NOT NULL CHECK (cardinality(course_ids) BETWEEN 1 AND 100),
            generation bigint NOT NULL DEFAULT 1 CHECK (generation > 0),
            state text NOT NULL DEFAULT 'active' CHECK (state IN ('active', 'paused', 'reconnect')),
            snapshot_revision bigint NOT NULL DEFAULT 0,
            courses jsonb NOT NULL DEFAULT '[]',
            warnings jsonb NOT NULL DEFAULT '[]',
            last_synced_at timestamptz,
            next_sync_at timestamptz NOT NULL DEFAULT now(),
            UNIQUE (owner_id, host, account_id),
            UNIQUE (id, owner_id)
        );
        CREATE INDEX connections_due ON pace_sync.connections (next_sync_at, id) WHERE state = 'active';

        -- The OAuth grant writer is intentionally not present yet. Never put
        -- personal-preview tokens here. Only server-encrypted OAuth material.
        CREATE TABLE pace_sync.grants (
            connection_id uuid PRIMARY KEY,
            owner_id uuid NOT NULL,
            access_ciphertext text NOT NULL,
            expires_at timestamptz NOT NULL,
            FOREIGN KEY (connection_id, owner_id) REFERENCES pace_sync.connections(id, owner_id) ON DELETE CASCADE
        );

        CREATE TABLE pace_sync.items (
            connection_id uuid NOT NULL,
            owner_id uuid NOT NULL,
            source_id text NOT NULL,
            course_id text NOT NULL,
            payload jsonb NOT NULL,
            content_hash text NOT NULL,
            updated_at timestamptz NOT NULL DEFAULT now(),
            PRIMARY KEY (connection_id, source_id),
            FOREIGN KEY (connection_id, owner_id) REFERENCES pace_sync.connections(id, owner_id) ON DELETE CASCADE
        );
        CREATE INDEX items_owner_connection ON pace_sync.items (owner_id, connection_id, source_id);
        CREATE INDEX items_course ON pace_sync.items (connection_id, course_id);

        CREATE TABLE pace_sync.jobs (
            id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
            connection_id uuid NOT NULL,
            owner_id uuid NOT NULL,
            generation bigint NOT NULL,
            state text NOT NULL DEFAULT 'queued' CHECK (state IN ('queued', 'running', 'succeeded', 'failed', 'canceled')),
            requested_at timestamptz NOT NULL DEFAULT clock_timestamp(),
            available_at timestamptz NOT NULL DEFAULT now(),
            started_at timestamptz,
            finished_at timestamptz,
            lease_token uuid,
            lease_until timestamptz,
            attempts integer NOT NULL DEFAULT 0 CHECK (attempts >= 0),
            error_code text,
            FOREIGN KEY (connection_id, owner_id) REFERENCES pace_sync.connections(id, owner_id) ON DELETE CASCADE
        );
        -- One outstanding refresh per connection, independent of API/worker replicas.
        CREATE UNIQUE INDEX jobs_one_active ON pace_sync.jobs(connection_id) WHERE state IN ('queued', 'running');
        CREATE INDEX jobs_ready ON pace_sync.jobs(available_at, id) WHERE state = 'queued';
        CREATE INDEX jobs_expired ON pace_sync.jobs(lease_until, id) WHERE state = 'running';
        CREATE INDEX jobs_owner ON pace_sync.jobs(owner_id, id);

        REVOKE ALL ON ALL TABLES IN SCHEMA pace_sync FROM PUBLIC, anon, authenticated;
        ALTER TABLE pace_sync.connections ENABLE ROW LEVEL SECURITY;
        ALTER TABLE pace_sync.grants ENABLE ROW LEVEL SECURITY;
        ALTER TABLE pace_sync.items ENABLE ROW LEVEL SECURITY;
        ALTER TABLE pace_sync.jobs ENABLE ROW LEVEL SECURITY;

        CREATE POLICY connections_owner ON pace_sync.connections FOR SELECT TO pace_sync_api
            USING (owner_id = nullif(current_setting('pace.owner_id', true), '')::uuid);
        CREATE POLICY items_owner ON pace_sync.items FOR SELECT TO pace_sync_api
            USING (owner_id = nullif(current_setting('pace.owner_id', true), '')::uuid);
        CREATE POLICY jobs_owner_read ON pace_sync.jobs FOR SELECT TO pace_sync_api
            USING (owner_id = nullif(current_setting('pace.owner_id', true), '')::uuid);
        CREATE POLICY jobs_owner_insert ON pace_sync.jobs FOR INSERT TO pace_sync_api
            WITH CHECK (owner_id = nullif(current_setting('pace.owner_id', true), '')::uuid);
        CREATE POLICY jobs_owner_update ON pace_sync.jobs FOR UPDATE TO pace_sync_api
            USING (owner_id = nullif(current_setting('pace.owner_id', true), '')::uuid)
            WITH CHECK (owner_id = nullif(current_setting('pace.owner_id', true), '')::uuid);

        CREATE POLICY connections_worker ON pace_sync.connections TO pace_sync_worker USING (true) WITH CHECK (true);
        CREATE POLICY grants_worker ON pace_sync.grants FOR SELECT TO pace_sync_worker USING (true);
        CREATE POLICY items_worker ON pace_sync.items TO pace_sync_worker USING (true) WITH CHECK (true);
        CREATE POLICY jobs_worker ON pace_sync.jobs TO pace_sync_worker USING (true) WITH CHECK (true);
        GRANT SELECT ON pace_sync.connections, pace_sync.items, pace_sync.jobs TO pace_sync_api;
        GRANT INSERT (id, connection_id, owner_id, generation, requested_at),
              UPDATE (requested_at) ON pace_sync.jobs TO pace_sync_api;
        GRANT SELECT, UPDATE ON pace_sync.connections TO pace_sync_worker;
        GRANT SELECT ON pace_sync.grants TO pace_sync_worker;
        GRANT SELECT, INSERT, UPDATE ON pace_sync.items, pace_sync.jobs TO pace_sync_worker;
        GRANT DELETE ON pace_sync.items TO pace_sync_worker;
    """)


def downgrade():
    # Explicitly destructive: only for a disposable development database.
    op.execute("DROP SCHEMA pace_sync CASCADE")
    op.execute("DROP ROLE pace_sync_api")
    op.execute("DROP ROLE pace_sync_worker")
