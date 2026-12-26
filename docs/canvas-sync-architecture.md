# Canvas sync architecture

## Production foundation

The production path separates serving coursework from fetching it from Canvas.
Pace's Rust API service, worker processes and scheduled dispatcher can run as
independent deployments, with no browser affinity or in-memory job ownership.

```text
Web / iOS / Android
      | Supabase Auth access token
      v
Stateless Rust API replicas ---- read cached coursework / enqueue ----+
                                                                    |
                      Supabase Postgres (private pace_sync schema) -+
                            ^                     ^
                            |                     |
                  scheduled dispatcher      worker replicas
                                                  |
                                     bounded HTTPS requests to Canvas
```

The existing private personal-token preview remains unchanged architecturally:
it displays saved coursework immediately and silently checks Canvas on page
reload. Production credentials must use institution-approved OAuth; personal
preview tokens are not a substitute.

### API contract

All of these endpoints require a verified Pace account and return private,
non-cacheable responses. Account ownership is derived from the JWT, not a
client-supplied user ID.

| Endpoint | Purpose |
| --- | --- |
| `GET /v1/connections` | List owned connections and their sync state |
| `GET /v1/connections/{id}/coursework` | Read persisted courses, items and warnings, without contacting Canvas |
| `POST /v1/connections/{id}/sync` | Enqueue or coalesce a refresh; return HTTP 202 and an operation ID |
| `GET /v1/operations/{id}` | Check the durable operation state |

Coursework is paginated by stable source ID (default 100, max 200 items per
page). Pass the returned `next_cursor` as `after` and the connection's
`snapshot_revision` as `revision` on subsequent pages. A 409 indicates that
the snapshot changed; restart the pagination sequence rather than mixing
revisions.

The eventual authenticated client should render its saved data first, fetch
the server snapshot independently of sync, and request or observe updates
without a blocking progress banner. Poll when a refresh has been requested
with backoff; pause when hidden and stop when terminal. A failed sync must
leave the last known coursework visible, with actionable errors in settings.
No authenticated client integration is enabled by this foundation.

### Durable execution

- A partial unique index permits one queued or running job per connection.
  Concurrent requests return the same operation. A refresh requested after
  the worker began a check coalesces into a follow-up run.
- Workers claim jobs using short row-lock transactions with
  `FOR UPDATE SKIP LOCKED`. They release locks while contacting Canvas.
  A 180-second lease allows another replica to recover abandoned work;
  a lease token and connection generation fence stale writes. The upstream
  fetch is bounded to 120 seconds.
- Transient upstream failures back off with jitter, respecting Canvas
  Retry-After, up to five attempts. Invalid or missing OAuth grants mark the
  connection as needing reconnection; the previous cache remains readable.
- A successful snapshot commits its changes and job state atomically.
  Content hashes avoid rewriting identical items; confirmed Canvas aliases
  consolidate identities; absent items are retained on partial visibility
  loss. Planner edits are not stored in these source tables.
- The dispatcher checks due connections every 30–40 seconds and schedules
  another check 15 minutes after success. It enqueues at most 100
  connections per pass. Multiple dispatcher replicas are safe; monitor
  due-connection lag and adjust throughput as needed.
- The API role cannot read encrypted grants. Both application roles have
  access only to the private source schema, with per-account row-level
  security for API reads/enqueue. The worker role needs cross-account
  access to process its jobs; never expose its connection string to clients.

## Staging setup (not yet provisioned)

Use a dedicated **Pace staging** Supabase project or disposable development
Postgres with the Supabase `auth.users` schema and roles. Do not apply the
migration to an unrelated project. Keep a backup and validate the migration
and role permissions in staging before production. Build the Rust binary and review the SQL before applying it:

```sh
cd services/api
cargo build --locked
# Set PACE_SYNC_MIGRATION_DSN securely in the migration process environment.
cat migrations/0001_canvas_sync.sql
psql "$PACE_SYNC_MIGRATION_DSN" -v ON_ERROR_STOP=1 -f migrations/0001_canvas_sync.sql
```

Apply the SQL once on a new database. Existing databases at `0001_canvas_sync` already have this schema. Use PostgreSQL connection URLs for the API and worker DSNs. Use a
migration-only privileged connection capable of creating the two NOLOGIN
group roles and private schema. Provision two separate LOGIN roles outside
the migration with generated passwords, membership in `pace_sync_api` or
`pace_sync_worker` respectively, and no superuser, BYPASSRLS, database/role
creation or unrelated application permissions. Verify effective grants;
do not reuse the migration role or Supabase service-role key. Configure
verified TLS for remote database connections. Use the database direct or
a pooler that supports prepared statements. The API sets the owner ID inside each transaction.

Supply runtime secrets through the hosting environment (not source control):

| Process | Configuration |
| --- | --- |
| API | Supabase Auth settings, `PACE_SYNC_API_DSN`, `PACE_SYNC_POOL_SIZE` |
| Worker | `PACE_SYNC_WORKER_DSN`, server-only `PACE_SYNC_CREDENTIAL_KEY`, Canvas host allowlist, concurrency and pool size |
| Dispatcher | `PACE_SYNC_WORKER_DSN`, pool size |
| Deployment migration | `PACE_SYNC_MIGRATION_DSN` only |

Use the same worker encryption key across worker replicas, separate from the
personal-preview cookie key. The optional worker process only consumes
encrypted, unexpired OAuth access grants; it never stores or accepts a raw
personal token. Grant creation, refresh-token rotation, consent and disconnect
are gated on an approved Canvas OAuth integration.

Run each command as a separate process/container from `services/api`:

```sh
cargo run --locked
cargo run --locked -- worker --slots 2
cargo run --locked -- worker --scheduler
```

Set `PACE_PERSONAL_CANVAS_IMPORT=0` in shared deployments. With sync DSNs
unset, the original private preview works without a database or queue.
The API readiness endpoint checks storage access when configured.

## Scaling and rollout

Start with small pools (four connections per process), two concurrent
connection jobs per worker and the adaptive Canvas request cap of four
per job. Total outbound concurrency depends on worker count times slots
times the per-job cap; it is not a global provider-wide limiter. Set a
connection budget across replicas and monitor queue age, sync duration,
Canvas 429s, expired leases, database pool saturation and cache-read latency.
Add shared ingress/provider rate limits before opening broad public access.
Use one dispatcher initially, increasing its batching/replicas if scheduling
lag grows. Archive or prune terminal jobs under an explicit retention policy
before sustained high-volume rollout.

Postgres provides the initial durable queue and source cache without a
separate broker. If queue traffic starts competing with cache traffic,
move dispatch to a managed broker using a transactional outbox and retain
idempotency and ownership in the database. No broker is required for
the current foundation.

Remaining before production: institutional OAuth approval and callback,
encrypted refresh-token lifecycle, connection/course management and
disconnect, account-authenticated client integration, cross-device planner
storage, staging migration/role tests, and realistic load testing. The
existing personal-preview path continues to work while those are completed.

To verify actual Postgres locking, RLS, cache pagination and fenced writes,
run `cargo test --locked worker:: -- --ignored` with `PACE_SYNC_TEST_DSN` pointing to
an **empty, disposable, already migrated** test database and explicitly set
`PACE_SYNC_TEST_ALLOW_MUTATION=1`. The test requires migration-role
permissions for synthetic users and test-only role switching. It skips unless
both settings are supplied. Never use a shared or production database.
