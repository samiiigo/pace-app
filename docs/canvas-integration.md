# Canvas integration — personal preview and OAuth rollout

## 1. Personal testing (implemented)

FastAPI is the only Canvas API integration. Both launch clients use its
`/v1/canvas/personal` endpoint. There is no separate Node.js Canvas backend.
Canvas is the source of coursework and submission state; Pace owns the
student's estimates, study sessions, steps, and progress.

The personal-token flow is **for the developer's own Canvas student account
only**. It is disabled by default in the backend example and must not be enabled
on a shared/public deployment. Canvas requires OAuth for multi-user applications;
do not ask other students to paste personal tokens.

### Obtain your token

1. Sign in to [Texas State Canvas](https://canvas.txstate.edu/) normally.
2. Open **Account → Settings** (or navigate to your Canvas profile/settings page).
3. Under **Approved Integrations**, select **New Access Token**. Give it a clear
   purpose, e.g. Pace personal development, and choose an expiration if offered.
4. Copy the token when Canvas displays it. If token creation is not available,
   ask campus IT whether personal developer testing is permitted. Do not bypass
   an institutional restriction.
5. Paste it only into your own private Pace instance. Never put a Canvas token
   in Git, an environment file, Xcode scheme, URL, chat, or frontend bundle.
   Revoke the token in Canvas if you stop testing or suspect exposure.

### Start the backend and clients

Install Python 3.12 locally if it is not installed (the API needs Python 3.10+;
the container and CI use 3.12).

```sh
cd services/api
python3.12 -m venv .venv
source .venv/bin/activate
python -m pip install -e '.[test]'
cp -n .env.example .env
```

In the ignored `services/api/.env`, set:

```dotenv
PACE_PERSONAL_CANVAS_IMPORT=1
PACE_CANVAS_HOSTS=canvas.txstate.edu
PACE_CORS_ORIGINS=http://localhost:3000,http://127.0.0.1:3000
PACE_CANVAS_CONNECTION_KEY=<generated Fernet key>
```

Generate the connection encryption key **once** using the activated Python
environment (never use a Canvas token as this key):

```sh
python -c 'from cryptography.fernet import Fernet; print(Fernet.generate_key().decode())'
```

Copy the result into the ignored `.env`. Keep this key stable across API restarts
and private preview replicas. Changing it invalidates remembered connections.
Do not put it in the web client, Git or logs.

Keep the existing Supabase project configuration in that file. No Supabase
service-role key or Canvas token is needed to start the backend. Leave the
personal preview off in staging and production. Run locally:

```sh
uvicorn pace_api.main:create_app --factory --env-file .env --reload
```

- **Web:** in another terminal, run `cd apps/web && npm ci && npm run dev`.
  Development defaults to FastAPI on port 8000, using the same loopback hostname
  as the web page. To override, copy
  `apps/web/.env.example` to `.env.local` in that directory and set
  `NEXT_PUBLIC_PACE_API_BASE_URL` to the trusted Pace API origin. If Next.js
  uses a different web port, add its exact origin to the backend's CORS list.
  In setup or **Settings → Canvas & Outlook**, choose **Connect Canvas**.
  The web app and API must be same-site (e.g. localhost on both ports, or
  private HTTPS subdomains of the same domain) for the Strict cookie.
- **iOS:** run the Debug scheme. For the simulator, use
  `PACE_API_BASE_URL=http://127.0.0.1:8000` (the default when a custom URL is not
  supplied). To override, go to **Product → Scheme → Edit Scheme → Run →
  Arguments → Environment Variables**. For a physical device, use a trusted
  HTTPS API address on a private network. Under **Settings → Canvas & Outlook**,
  open **Import Canvas coursework**.
- Enter your school host and token, load courses, check the authenticated account
  name, select up to 100 active student courses, and import.
- **Web:** after the first successful import, Pace remembers your token for up
  to 90 days in an encrypted, HttpOnly, SameSite=Strict cookie, Secure over
  HTTPS. Every full page reload fetches a new snapshot of selected courses from
  Canvas; saved coursework stays visible while the request runs. New active
  courses are discovered during sync. Use **Manage courses** to add or remove
  selected courses without entering a token. Deselected course assignments and
  sessions are hidden, not deleted. **Sync now** triggers the
  same sync immediately. Use **Reconnect Canvas** when a token
  expires, is revoked, or the cookie is missing. Existing imports from before
  this feature need one reconnection. **Connection settings → Remove Canvas import** forgets the saved
  connection and removes imported coursework from the local workspace; revoke
  the Canvas token in Canvas if you no longer need it. On browsers supporting
  Web Locks, refreshes from tabs on the same origin are serialized. A completed
  check that began after a waiting reload was requested can satisfy that reload;
  older checks cannot. Browsers without Web Locks keep single-tab protection.
- **iOS Debug:** the existing manual import continues to accept the token each
  time. Never switch accounts within an existing imported workspace; export
  then reset if you need a different account.

### API contract

| Method | Path | Result |
| --- | --- | --- |
| GET | `/v1/canvas/personal` | Whether personal testing is enabled |
| POST | `/v1/canvas/personal` | `site`, `token`, optional `expectedAccountId`: verified Canvas account and active courses |
| POST | `/v1/canvas/personal` | Same fields plus `courseIds` and `expectedAccountId`: normalized coursework snapshot |
| POST | `/v1/canvas/personal` | With `remember: true` on successful web import, set the encrypted cookie; later omit `token` and supply the original host/account ID |
| POST | `/v1/canvas/personal` | Remembered refresh with `Accept: application/x-ndjson`: stream verified complete courses, followed by final metadata or an error |
| POST | `/v1/canvas/personal/disconnect` | Clear the browser connection cookie (approved web origin only) |

Course and account IDs are strings so large Canvas identifiers remain exact on
web and iOS. Every sync checks the token's own account and its currently active
courses. Assignment-backed quizzes/discussions use the original assignment IDs;
standalone items have a distinct kind-specific ID. Source aliases connect items
that become graded without moving their local plan. Clients never merge by title.

A completed import returns `host`, `accountId`, `courseIds`, `courses`, `importedAt`,
`assignments` and `warnings`. Each coursework entry contains title, course,
course ID, kind, student-specific due date (or null), plain-text instructions
(or null if unavailable), Canvas URL, official submission status, submitted flag,
and source aliases. Existing assignment IDs from the old importer still work.
Existing local estimates, steps, edits, sessions, timers, pins and completion
are not overwritten by source refresh. Newly imported already-submitted,
graded, excused or pending-review coursework starts as complete in Pace;
subsequent Canvas state changes don't override the student's local completion.
Missing items and courses are retained, never silently deleted. Automatic web
sync sends `refreshExisting: true`, so courses that are no longer active do not
block refreshing other selected courses. Newly discovered courses require opt-in
  through Manage courses.

The web refresh negotiates a newline-delimited JSON stream, applying only
fully read, identity-checked courses as they arrive. A final `complete` event
updates the last-successful-sync timestamp and course metadata; an `error`
event (or interrupted stream) keeps the old timestamp, saved coursework and
any completed course updates. Initial imports, course selections and iOS
retain the complete JSON snapshot contract. Unchanged course records are not
rewritten in the browser.

The integration obtains:

- Current user profile (only the account ID and name are passed to the client).
- Active student courses.
- Student-visible assignments, instructions, effective due dates and the
  requesting student's submission (including graded discussions and quizzes).
- Classic quiz metadata and visible standalone quiz instructions, plus the
  student's own quiz submission status on non-assignment-backed quizzes.
  If the course quiz-list endpoint responds with 403 or 404, Pace keeps
  assignment-backed quizzes and supplements them using the student-visible
  Planner feed for affected courses in batches (180 days back and 90 days
  ahead). If a combined request is denied, retry the individual courses. The fallback
  may not include every standalone quiz; when submission metadata is absent,
  Pace reports Status unavailable rather than guessing.
  New Quizzes are imported from their assignment records, where Canvas exposes
  them. No quiz questions, answers, peer submissions or discussion replies are read.
- Discussion titles and prompts, including standalone ungraded discussions.
  An ungraded discussion has no official assignment submission status; Pace
  labels it Not graded rather than inventing a completion status.

HTML is converted to plain text, never rendered as active markup. Instructions
are bounded to 100,000 characters per item; referenced file contents, embedded
media, rubrics and protected quiz material are not fetched in this preview.
Open the original item in Canvas for those details.

Requests are read-only, with validated same-host pagination links, no redirects,
bounded retries and a 120-second import deadline. Independent course and
coursework requests run concurrently through a shared per-snapshot gate.
It starts at two simultaneous requests (or one if configured), lowers to one
under quota pressure, and only grows toward the configured cap when Canvas
reports healthy quota. The default cap is four; set
`PACE_CANVAS_MAX_CONCURRENCY=2` to use a more conservative limit. A 429 pauses other requests in the
snapshot, honors short Retry-After delays with jitter, or tells the user to retry
later. Logs include endpoint categories, counts, timings, quota and throttle
counts, without course identifiers, credentials, request URLs or coursework.
The planner shows saved coursework and refreshes it quietly. Sync progress
is only indicated in connection settings; actionable failures are still visible.
An expired/revoked credential returns 401; different accounts or stale course
selections return 409. A failed assignment page aborts the snapshot. If the
school doesn't permit an optional quiz/discussion endpoint, Pace returns
visible coursework with a warning and retains previously imported items.

### Current boundaries

- Supabase Auth remains Pace's account identity provider. Personal preview
  authenticates **Canvas** with your personal token, not a Pace account.
- The personal token is sent in an HTTPS JSON body (loopback HTTP only for local
  testing) and used as a bearer header upstream. The private web preview stores
  only a server-encrypted, authenticated cookie, bound to the approved web
  origin and verified Canvas account/host. It is not accessible to JavaScript,
  and neither the raw token nor encrypted cookie is in workspace exports or
  localStorage. The cookie is not renewed on every sync. It is a browser-local
  credential, not a Supabase account credential; iOS does not use this cookie.
- Imported records, source identity and selected course IDs remain in the
  existing on-device/browser planner. The web reload refresh needs the API to
  be running; offline or rate-limited refreshes keep previously saved work.
  There is no cross-device sync, server-side background refresh while all
  devices are closed, or Canvas write access yet.
- The adapter is stateless, so API containers can scale independently; the
  private preview itself is not an internet-facing multi-user service.
- Older imported workspaces have no recorded Canvas account ID; use your original
  account the first time to bind it. The new flow checks account ID thereafter.

## 2. Enable institutional OAuth (future)

Ask **TXST IT / the Canvas root-account administrator** for a *scoped Canvas
REST API OAuth2 developer key* for Pace, not a department-wide personal token
or an LTI registration unless they separately require one.

Propose:

- A test/staging developer key and approved test student account first, followed
  by a production key and formal approval.
- Client ID and client secret, with the key enabled in the university's Canvas
  account. Receive the secret through an approved secure channel.
- A registered HTTPS redirect URI such as
  `https://api.<your-pace-domain>/v1/oauth/canvas/callback` (replace with the
  actual API domain; this route is planned, not deployed yet).
- The following minimal read-only scopes for the current feature set:

```
url:GET|/api/v1/users/:user_id/profile
url:GET|/api/v1/courses
url:GET|/api/v1/courses/:course_id/assignments
url:GET|/api/v1/courses/:course_id/quizzes
url:GET|/api/v1/courses/:course_id/quizzes/:quiz_id/submissions
url:GET|/api/v1/planner/items
url:GET|/api/v1/courses/:course_id/discussion_topics
```

Ask IT to confirm which course content and submission metadata can be stored,
retention/deletion requirements, whether AI processing is approved, and any
pilot/security review requirements. No submission or grade modification scopes
are needed. Later features such as file extraction require separate approved scopes.

### Planned implementation after approval

1. Sign into Pace with Supabase Auth first. Start Canvas connection using the
   verified Pace principal and an approved institution configuration.
2. Create a short-lived, single-use OAuth state tied to the Pace account and
   originating client. Open Canvas consent in the system browser.
3. Exchange the returned authorization code on FastAPI only, using the
   institution's client secret. Link the verified Canvas host and account ID to
   the Pace user. Never send the secret or Canvas refresh token to any client.
4. Store provider access and refresh tokens encrypted in server-side,
   account-scoped storage; maintain expiration, grant state, selected courses,
   source aliases and revocation. Keep client credentials in a server vault.
5. Reuse the current read-only Canvas adapter with the OAuth access token.
   Persist coursework and source revisions in Supabase Postgres with ownership
   checks, RLS and transactional merge logic. Refresh tokens under a per-
   connection distributed lock; pause and request consent if renewal fails.
6. Queue initial and incremental sync jobs. Use a shared rate limiter and
   worker leases/idempotency to scale background refresh independently of API
   replicas. Reconcile scheduling after deadline changes without overwriting
   pinned sessions or confirmed effort.
7. Add disconnect, revoke, deletion, audit and cross-account isolation tests.
   Disable the personal token route in every shared environment.

This is the upgrade path, not an implemented OAuth service. Canvas documents
one-hour access tokens for modern OAuth keys and refresh-token renewal.

## Official references

- [Canvas OAuth2 overview and personal token policy](https://developerdocs.instructure.com/services/canvas/oauth2/file.oauth)
- [Developer keys and scopes](https://developerdocs.instructure.com/services/canvas/oauth2/file.developer_keys)
- [OAuth2 endpoints](https://developerdocs.instructure.com/services/canvas/oauth2/file.oauth_endpoints)
- [Canvas assignments](https://developerdocs.instructure.com/services/canvas/resources/assignments)
- [Canvas LMS REST API](https://developerdocs.instructure.com/services/canvas)
- [Planner items](https://developerdocs.instructure.com/services/canvas/resources/planner)
- [Classic quizzes](https://developerdocs.instructure.com/services/canvas/resources/quizzes)
- [Quiz submissions](https://developerdocs.instructure.com/services/canvas/resources/quiz_submissions)
- [Discussion topics](https://developerdocs.instructure.com/services/canvas/resources/discussion_topics)
- [Pagination](https://developerdocs.instructure.com/services/canvas/basics/file.pagination)
- [Throttling](https://developerdocs.instructure.com/services/canvas/basics/file.throttling)
