# Pace API — authentication and Canvas

FastAPI is the central application API. Supabase Auth owns account registration,
sign-in, verification, password reset, refresh and sign-out. Web clients call the cookie-backed `/v1/auth` routes; the API exchanges credentials
with Supabase Auth and returns only the verified identity. Native clients use `/v1/native-auth` to obtain Supabase sessions, store tokens securely, and send **only the access token** to account APIs as `Authorization: Bearer <access token>`. Both platforms support email and PKCE-based Google/Microsoft signin.

## Assignment planning with OpenRouter

Add `OPENROUTER_API_KEY` to the API's ignored `.env` and restart the API.
The default model is `openai/gpt-4.1-mini`. Set `OPENROUTER_MODEL` to select
another model that supports strict JSON schema output. Signed-in web and iOS
users can open an assignment and choose **Action plan → Plan with AI**.
For local preview without signing in, set `PACE_LOCAL_AI=1` only on a private
loopback development server. Leave it disabled on shared deployments.

**Generate plan** sends the title and instructions through Pace to OpenRouter
and the selected provider. Pace masks HTTP links, email addresses and long
numbers before sending. Other identifying details can remain in the text.
The API checks each quote against this text. Students review each proposed step
and its time estimate before applying changes to the local assignment.
Applying replaces existing steps and their completion state and updates the
estimate. Each API worker allows 20 attempts per account per 24 hours in memory.
Restarting the worker resets its counters.

## Run locally

Use Python 3.10+ (3.12 matches the container).

```sh
cd services/api
python3.12 -m venv .venv
source .venv/bin/activate
python -m pip install -e '.[test]'
cp -n .env.example .env
uvicorn pace_api.main:create_app --factory --env-file .env --reload
```

The example uses Pace's Supabase project URL. Supply a different URL for staging.
Set `SUPABASE_PUBLISHABLE_KEY` to the project's publishable key for web sign-in.
For bearer-only clients with asymmetric RSA or EC signing keys, no API key or
signing secret is required for token verification. Legacy HS256 tokens require
an Auth network request; migrating to asymmetric keys is recommended for scale.
Never use the service-role key, secret key or JWT signing secret here.

Configure email/password sign-in and confirmation/recovery codes in the existing
Supabase dashboard. No schema change is needed. See the [web authentication guide](../../docs/authentication.md)
for configuring the web login and using the current bearer-token endpoint.

```sh
curl http://127.0.0.1:8000/health/live
curl http://127.0.0.1:8000/v1/me
# Expected: 401 without a token.
# With a short-lived access token from a signed-in test account:
curl -H "Authorization: Bearer $PACE_ACCESS_TOKEN" http://127.0.0.1:8000/v1/me
# Expected: {"id":"<Supabase user UUID>","email":"<user email>"}
```

Open `http://127.0.0.1:8000/docs` for OpenAPI documentation. Don't commit
tokens or put them in URLs, logs or shared shell history.

## Personal Canvas preview

See the [Canvas integration guide](../../docs/canvas-integration.md) for the
complete flow and requested IT scopes. Set `PACE_PERSONAL_CANVAS_IMPORT=1` only on
your private local API, then restart. The default approved school host is
`canvas.txstate.edu`; additional exact institution hostnames can be configured
with `PACE_CANVAS_HOSTS`. The web and iOS clients use the same
`GET/POST /v1/canvas/personal` endpoint for capability, authenticated Canvas
course discovery and read-only coursework snapshots. For the private web
preview, set a stable `PACE_CANVAS_CONNECTION_KEY` (see the integration guide).
The API encrypts the verified connection in a browser-only HttpOnly cookie
when requested and permits token-less discovery and sync from the approved
origin. The personal token is never written to the workspace, database, or logs.
iOS continues using per-request credentials. This endpoint is deliberately separate
from Supabase account authentication and disabled in multi-user deployments.

### Canvas refresh performance

The default per-snapshot concurrency cap is four. Requests start at two
and only grow with healthy Canvas quota headers; lower
`PACE_CANVAS_MAX_CONCURRENCY` if real Canvas latency or throttling warrants it.
The browser shows
saved coursework immediately and applies completed courses as the refresh
streams back. It still requests fresh data on reload.

Run a repeatable benchmark from `services/api` (with the test dependencies
installed). All requests go through a mock transport with synthetic data:

```sh
python tests/benchmark_canvas.py --delay-ms 100 --runs 3
python tests/benchmark_canvas.py --delay-ms 100 --runs 3 --concurrency 1
python tests/benchmark_canvas.py --courses 9 --delay-ms 100 --runs 3 --remaining-quota 500
```

On a December 20, 2026 local benchmark with five courses, 60 items and
100 ms simulated response latency, the original sequential implementation
took a median of 2.24 seconds. The optimized implementation took 1.22 seconds
with accessible quiz lists and 1.12 seconds with restricted quiz lists
(22 and 18 requests, respectively). These are synthetic comparison results,
not measured Texas State Canvas latency. Actual network, pagination,
processing time, and provider throttling will vary.

With nine courses and simulated healthy quota, the four-request adaptive
cap and priority for course-completing quiz-status requests reduced the
median full refresh from 2.03 s to 1.32 s (accessible quiz lists) and from
1.73 s to 1.22 s (restricted quiz lists). The first completed course with
accessible quiz lists was ready in 0.61 s instead of 1.63 s in this mock.

## Account-owned Canvas sync foundation

See the [production Canvas sync architecture](../../docs/canvas-sync-architecture.md)
for database setup, separate API/worker credentials, migration, scheduled dispatcher,
durable operations, and the authenticated cache API. Install with
`python -m pip install -e '.[test,sync]'` to enable it. It is optional
and deliberately not activated until institutional OAuth and staging validation
are complete.

## Authentication and scaling

- `GET /v1/me` retrieves only the identity authenticated by the bearer token.
- Import `current_user` as a FastAPI dependency on future account-owned
  endpoints; derive ownership from the principal, never request-supplied IDs.
- The API enforces issuer, audience, expiry, issuance time, user UUID, role,
  session ID and signature. Anonymous, service-role and invalid tokens fail.
- Asymmetric keys are fetched only from the configured Supabase project and
  cached for five minutes per replica, with a refresh cooldown. No local user
  sessions, passwords, or refresh tokens are stored.
- JWTs may remain valid until expiry after signing out; sensitive account
  operations added in the future must check active sessions server-side.
- The web sign-in screens use HttpOnly, same-site cookies and exact origin checks.
  The browser exchanges no access or refresh tokens in JavaScript.
  Anonymous and account-scoped local workspaces remain separate. iOS keeps native sessions in Keychain and uses the system browser for social login.
  Centralized planner persistence is still pending.

## Tests and container

```sh
python -m pytest
docker build -t pace-api .
docker run --rm --env-file .env -p 127.0.0.1:8000:8000 pace-api
```

Deploy identical containers behind a load balancer with no session affinity.
Use `/health/live` as the liveness probe and `/health/ready` as the startup/
readiness probe (checks the source cache when account sync is configured).
Provide runtime environment variables per deployment. Restrict
`PACE_CORS_ORIGINS` to approved web origins and use HTTPS. Scale replicas
independently; deploy workers separately and apply shared ingress rate
limits before public rollout. The tests use isolated signing keys and mock Supabase and Canvas responses, so they
do not need live user accounts or project credentials.

References: [Supabase JWT verification](https://supabase.com/docs/guides/auth/jwts)
and [Supabase signing keys](https://supabase.com/docs/guides/auth/signing-keys).
