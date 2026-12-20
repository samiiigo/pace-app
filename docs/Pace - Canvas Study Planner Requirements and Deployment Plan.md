**Version 1.0 · December 15, 2026 · Proposed product and engineering specification**

A student opens Today and sees what to do next, how long it should take and where it fits before the deadline. The planner reads Canvas, proposes an editable sequence of actions, books study sessions during free time and learns from the student’s confirmed work time.

Build one product for iOS and web. Use AI to interpret instructions, a deterministic scheduler to enforce deadlines and a small personal model to estimate effort. Keep background work on the server so the plan stays current while all devices are closed.

# 1  Product scope

| Stage | Required capabilities |
| - | - |
| Private pilot | iOS and web clients, read-only Canvas sync, manual tasks, PDF and DOCX extraction, editable steps, personalized estimates, timers, Outlook availability and publishing, opt-in automatic booking, conflict recovery, in-app alerts and data controls |
| Public release | Add Google Calendar, combined availability across accounts, push reminders, multiple institution configurations, estimate history and accessibility verification |
| Later | Direct iCloud integration, scanned-document OCR after review, widgets, group planning and conversational replanning |

The planner never submits assignments, starts quiz attempts, changes Canvas records, reads email or moves unrelated calendar events. Students can use the iOS app with Outlook or Google without an iCloud integration.

**First dependency.** For a Texas State pilot, request a scoped REST API OAuth developer key, approved callback URLs and a test account through campus IT. [Canvas requires OAuth for multi-user apps](https://developerdocs.instructure.com/services/canvas/oauth2/file.oauth) and the institution must [enable the appropriate developer key](https://developerdocs.instructure.com/services/canvas/oauth2/file.developer_keys). The [TXST external tools process](https://services.txst.edu/TDClient/39/ITAC/KB/Article/88/Canvas-External-Apps-FAQ) concerns LTI. Confirm the separate REST API approval path, permitted storage and whether third-party AI processing is allowed.

Start with Outlook because [TXST uses BobcatMail](https://itac.txst.edu/incoming/apps.html). Verify Microsoft tenant consent independently. While approvals are pending, develop against synthetic Canvas responses, pasted instructions, manual busy windows and an internal agenda. Label demo data clearly. Live integration tests remain a pilot requirement.

## Example student journey

A lab requires a script and a PDF with two plots by Friday at 5 pm. The student wants to finish two hours early. A Thursday work shift is already on the calendar. The starting estimate is 100 minutes and similar labs have taken 25% longer. Reserve 125 minutes.

| Scheduled time | Next action | Effort |
| - | - | - |
| Wednesday 7–7:50 pm | Run the starter script and implement the changes | 50 min |
| Thursday 10–10:50 am | Check the output and export both plots | 50 min |
| Friday 1–1:25 pm | Verify the PDF and submit both files in Canvas | 25 min |

If Thursday’s session becomes unavailable and only 30 replacement minutes fit, show **20 more minutes needed before Friday at 3 pm**. Offer a specific additional window or a shorter buffer. Preserve the official deadline. When the student finishes, ask whether the measured 110 minutes is accurate and update future lab estimates once.

# 2  Student experience

| ID | Screen | Required behavior |
| - | - | - |
| UX-01 | Setup | Sign in, select school and courses, connect calendars separately, confirm time zone, preferred hours, quiet hours, breaks, daily cap and deadline buffer. Allow manual mode. |
| UX-02 | Today | Show the next concrete action, course, due time, remaining minutes, upcoming session, conflicts and last sync. Start a timer in one tap. |
| UX-03 | Inbox | Filter by course, due date, overdue, incomplete instructions, unscheduled or completed. Add, ignore, reopen and undo. Highlight source changes. |
| UX-04 | Assignment | Show original link, deliverables, evidence, dependencies, confidence, estimated range and separate local and Canvas statuses. Edit steps or minutes without losing the original. |
| UX-05 | Week | Distinguish busy, proposed, published and pinned sessions. Offer agenda view, drag to move, a keyboard-accessible time picker and unplaced minutes. |
| UX-06 | Focus | Start, pause, resume on another device, enter time manually, stop early and confirm actual effort. A timer ending never marks a submission. |
| UX-07 | Settings | Choose calendar sources and destination, automation by course, private titles, reminders, learning controls, data export and account deletion. |
| UX-08 | Activity | Explain changes and show pending, synced, failed or needs-review status. Provide retry and safe undo. |

Use a compact agenda on phones and a week grid with a details pane on desktop. Target WCAG 2.2 AA. Test keyboard navigation, screen readers, text scaling, visible focus and color-independent states on real iOS devices and current major desktop browsers.

The iOS app caches the last agenda with its timestamp. Queue offline timer and checklist operations with unique IDs. Resolve competing edits on reconnect. Warn web users before navigating away with pending work. Calendar commits always need an online server check.

# 3  Canvas ingestion

**CV-01 · Authorization.** Use a registered school host, system browser and server-side [OAuth callback and token exchange](https://developerdocs.instructure.com/services/canvas/oauth2/file.oauth_endpoints). Associate provider user ID with host and internal account. Lock refresh per connection. Pause on revoked access. Never collect passwords or pasted personal tokens in shared deployments. The separate private, developer-only [personal Canvas preview](canvas-integration.md) uses a transient token to validate the adapter before OAuth approval.

| Endpoint under /api/v1 | Purpose |
| - | - |
| `GET /users/self/profile` | Bind the signed-in student, discarding unrelated fields |
| `GET /courses?enrollment_type=student&enrollment_state=active` | Populate the course picker |
| `GET /courses/{course}/assignments?include[]=submission&override_assignment_dates=true` | Inventory accessible coursework, including undated items and effective student deadlines |
| `GET /courses/{course}/quizzes`, `GET /courses/{course}/quizzes/{id}/submissions`, `GET /courses/{course}/discussion_topics` | Supplement assignment-backed coursework with student-visible quiz and discussion metadata |
| `GET /courses/{course}/assignments/{id}?include[]=submission` | Refresh an imminent or changed assignment |
| `GET /planner/items` with start and end dates | Discover quizzes, discussions, to-dos and events across a rolling window |
| `GET /files/{id}` | Resolve an authorized referenced document and discard transient download links |

**CV-02 · Inventory.** Fetch selected courses on connection. In the personal preview, supplement assignments with course quiz and discussion endpoints; production additionally uses the rolling Planner feed. Supplement the [assignment inventory](https://developerdocs.instructure.com/services/canvas/resources/assignments) with [Planner items](https://developerdocs.instructure.com/services/canvas/resources/planner) from 14 days ago through 90 days ahead. Join by assignment ID where available and retain alternate source IDs. Never merge by title alone. Treat announcements and calendar events as informational until explicitly converted.

**CV-03 · Correctness.** Preserve due, unlock and lock instants, accessible rubric, required formats, submission method, deep link and the student’s submission state. Do not convert missing status into completed work. Submitted or excused items stop future booking. Offer cleanup of unchanged future app events. Keep study history and require review on reopening.

**CV-04 · Changes.** Hash instructions and attachment versions separately from dates. A content change creates a new revision and a visible diff. Date changes trigger scheduling without paying for another analysis. Preserve student edits, pins and progress. For conflicting edits keep both versions until resolved.

**CV-05 · Resilience.** Follow [pagination links](https://developerdocs.instructure.com/services/canvas/basics/file.pagination) and respect [Canvas throttling](https://developerdocs.instructure.com/services/canvas/basics/file.throttling). One failed page must never cause deletions. Archive only after explicit removal or two successful complete inventories confirming absence. Show access loss separately.

Start with 30-minute Planner checks for active accounts, six-hour full inventories, due-soon refreshes and daily idle checks. Spread requests across time. Support manual refresh with a 60-second cooldown. Display the last completed inventory separately from partial checks. An undated item may wait for a full inventory.

# 4  From instructions to actions

**AI-01 · Extract evidence.** Sanitize HTML, preserve headings and extract readable text from permitted PDF and DOCX files in an isolated parser. Start with five files per assignment, 10 MB each and 50 pages total. Bound memory and decompression. For scans, inaccessible links or truncated text, identify the gap and allow manual entry.

**AI-02 · Generate steps.** Return deliverables, required formats, prerequisites, rubric checks, concrete steps, estimated base minutes and open questions. Distinguish required tasks from advice. For coding labs suggest setup, implementation, testing and final file checks. For discussions model initial posts and replies separately. For quizzes plan preparation using visible instructions only.

**AI-03 · Validate.** Link every claimed requirement to an actual source passage or explicit student confirmation. Resolve deadlines from structured fields. A conflict with a handout or missing critical material blocks automatic publishing and creates a review action. A model cannot invoke a provider or write to a calendar.

**AI-04 · Output contract.** Example of a validated step within the generated plan.

```json
{
  "revision": "lab7-r2",
  "kind": "coding_lab",
  "id": "export",
  "action": "Export both plots in one PDF",
  "required": true,
  "source": "handout:p2#s3",
  "dependsOn": ["run-tests"],
  "baseMinutes": 15
}
```

Validate IDs, evidence, positive bounded durations, revision and acyclic dependencies across the full plan. Retry invalid output once and fall back to an editable template. Cache by owner, content hash, model, prompt and schema version. Keep student corrections separate. Students who disable cloud AI retain manual checklists, estimation and scheduling.

# 5  Learning the student’s pace

**EST-01 · Baseline.** Estimate active minutes before personalization. Use pages, question count, coding complexity, testing and deliverables. Store the original baseline, its version, displayed forecast and student override separately. An override controls booking but never counts as actual effort.

**EST-02 · Actual time.** Keep one running timer per student across devices. Combine active intervals, remove pauses, merge overlaps and allow corrections or work done elsewhere. Prompt for review after unusually long sessions. Calendar duration, elapsed days and a submission timestamp do not measure effort.

**EST-03 · Update after every eligible completion.** Use a per-student weighted average of actual minutes divided by the original unpersonalized baseline. Newer work has more influence. Small histories borrow from broader categories. This can run inside the backend without training a model.

```text
ratio[i] = clamp(actual[i] / baseline[i], 0.4, 2.5)
weight[i] = 0.90 ^ number_of_newer_examples_in_group

smooth(group, prior, k) =
  (k * prior + sum(weight[i] * ratio[i])) / (k + sum(weight[i]))

student = smooth(all personal tasks, 1.0, 8)
kind    = smooth(same task type, student, 5)
pace    = smooth(same course and type, kind, 3)
forecast = round_up_to_5_minutes(new_baseline * pace)
```

Use the most recent 30 valid observations per group. An empty group inherits its prior. For the first 60-minute task completed in 90 minutes, the observed ratio is 1.50. The smoothed factors are 1.056, 1.130 and 1.222. The next similar 60-minute task forecasts **75 minutes**. Resetting the only observation returns it to 60 minutes.

**EST-04 · Quality controls.** Use one active observation per completed assignment. Exclude unconfirmed, interrupted, duplicate or materially rescoped work. Allow edit, exclusion and reset. Replay in completion order after corrections. Isolate incompatible baseline versions. A user who learns quickly should see shorter forecasts as well as longer ones.

**EST-05 · Explain the forecast.** Show comparable sample count, baseline, adjustment and confidence. With fewer than five similar tasks show low confidence and a provisional range of 75–150% of forecast. Later use the 20th and 80th percentiles of prior actual-to-forecast ratios as a planning range. Never imply guaranteed coverage.

**EST-06 · Remaining work.** Allocate rounded minutes proportionally to steps. Completed steps need no more time. Subtract confirmed active minutes from unfinished steps. If a step exceeds its estimate, ask for time remaining and offer a 15-minute extension. Update drafts immediately and preserve published sessions unless movement was authorized.

**Evaluation.** Freeze the original forecast before work starts. Compare baseline and personalized mean absolute error on the same subsequent completions using only history available at prediction time. Track signed bias, median error and underestimates over 30 minutes by type. Aim for a 10% relative error reduction after five observations across at least 100 later completions. Report sample sizes and per-student outcomes. Revert to baseline where performance worsens. Individual predictions can still be wrong.

# 6  Scheduling algorithm

| Constraint | Starting rule |
| - | - |
| Time | Store UTC instants and an IANA time zone. Expand local preferences per day across daylight saving changes. Use half-open intervals so adjacent appointments do not overlap. |
| Availability | Intersect study windows with free time. Subtract recurring and all-day busy events, exceptions, tentative commitments, breaks, quiet hours and pins. Ignore cancelled or explicitly free events. |
| Earliest start | Latest of now, unlock time, predecessor finish and student preference |
| Latest finish | Earliest applicable step deadline, due time or lock time minus the chosen buffer. Default buffer is two hours. |
| Missing or late work | Request a target when undated. For overdue work require a confirmed late-work target before any lock. Never change official deadlines. |
| Workload | Default to a rolling 14 days, 25–60 minute sessions, 10-minute breaks and 180 study minutes per day. Allow editing and protect indivisible tasks. |

1. **Snapshot.** Read versioned tasks, preferences, busy intervals and existing blocks. Round starts up and ends down to five-minute boundaries. Count valid published work exactly once against effort and capacity.

2. **Prioritize.** Compute slack as eligible minutes before target minus remaining unscheduled effort. Among ready steps use least slack, earliest target, explicit priority and stable ID. Recompute after placement. Suggest interim milestones for work beyond the horizon.

3. **Place.** Prefer preserving published times, then preferred hours, earlier finishes and fewer fragments. Reserve contiguous slots for indivisible work. Combine short tails with compatible work or disclose additional reserved time.

4. **Repair.** Attempt bounded swaps of up to two movable blocks. Revalidate dependencies, caps, breaks and availability. Flag invalid pins for review. Never move them automatically.

5. **Explain.** Return additions, moves, removals, reasons and unplaced minutes per task. Offer specific alternative windows. A heuristic can miss a valid solution, so describe the shortage in the current plan.

Replan on edits, newly busy time, missed sessions, completed steps or revised estimates. Coalesce concurrent triggers per student. Ask how much work occurred before treating a missed session as incomplete. Freeze imminent sessions within two hours by default and flag urgent conflicts. Identical snapshots must produce identical plans.

# 7  Calendar synchronization

**CAL-01 · Permissions.** Select multiple sources of busy time and exactly one destination. Use a dedicated Study Plan calendar. Show coverage and gaps. Match existing app blocks separately from the destination’s unrelated entries. Never assume an unavailable calendar is empty.

| Provider | Read availability | Publish sessions |
| - | - | - |
| Outlook | Use delegated `Calendars.ReadBasic` and [calendarView](https://learn.microsoft.com/en-us/graph/api/calendar-list-calendarview?view=graph-rest-1.0) with explicit offsets and pagination. Request minimal fields. | Request delegated `Calendars.ReadWrite` on enabling publishing and `offline_access` for background renewal. Use stable [transaction IDs](https://learn.microsoft.com/en-us/graph/api/calendar-post-events?view=graph-rest-1.0) per logical creation. |
| Google | Query [FreeBusy](https://developers.google.com/workspace/calendar/api/v3/reference/freebusy/query) with a free/busy scope. Request calendar-list access only for selection. Check per-calendar errors. | Use [calendar.app.created](https://developers.google.com/workspace/calendar/api/auth) for an app-created secondary calendar and stable [event IDs](https://developers.google.com/workspace/calendar/api/v3/reference/events/insert). |

**CAL-02 · User authority.** Offer internal planning, approval for each diff and opt-in automatic booking by course. Default to review. Moving and removing published events require separate controls. A pause switch invalidates queued write authorization. Use private titles such as “Study session” and authenticated links, without grades, guests or attachments.

**CAL-03 · Commit protocol**

1. Issue a five-minute preview including plan, consent and task revisions. Serialize commits per student. Reject stale selections and revalidate any approved subset.

2. Reserve blocks and persist intended operations plus an outbox record in one database transaction. Return pending status. Perform provider calls outside the transaction.

3. Before each write check fresh availability, current permission and source status. Exclude only the exact target block being moved. Stop affected changes when a new conflict appears.

4. Persist the external ID, provider version and last applied fields. On timeout reconcile by ID or matching metadata before retry. Hold ambiguous outcomes for review.

5. Recheck after writing. Concurrent external changes can still race a commit. Show partial success and repair only unresolved operations. Undo applies only to verified app-owned events that still match their last applied version.

**CAL-04 · External edits.** Refresh the planning window periodically and on demand. A student move becomes a pin. A deletion suppresses recreation until approved. Relinquish automatic management if attendees appear or ownership becomes ambiguous. Reconnect a missing destination. Deduplicate reminders by block, revision and type, cancel obsolete reminders and honor quiet hours.

# 8  Scalable architecture

Start with one modular Python/FastAPI codebase and separate API and worker processes. Keep API replicas stateless and independent of session affinity. Supabase Auth issues access tokens; the API verifies them using cached public keys and derives ownership from the token. Keep scheduling and estimation pure and testable without a network. Split worker pools when a slow queue affects another feature. This lets one developer ship a complete product while retaining independent scaling for expensive jobs.

```mermaid
flowchart TD
  M["iOS"] --> A["FastAPI API"]
  W["Next.js on Vercel"] --> A
  A --> D[("PostgreSQL and outbox")]
  T["Scheduled dispatcher"] --> D
  T --> Q["Azure Service Bus"]
  Q --> S["Canvas worker"]
  Q --> P["Analysis and scheduling"]
  Q --> C["Calendar worker"]
  S --> L["Canvas REST"]
  P --> AI["Approved AI endpoint"]
  C --> G["Microsoft Graph and Google"]
  S --> D
  P --> D
  C --> D
```

| Layer | Implementation and responsibility |
| - | - |
| Client | Swift and SwiftUI for iOS. Next.js and TypeScript for web. Both clients use the shared OpenAPI contracts. Adapt desktop grid, secure storage, notifications and deep links per platform. |
| Identity | Managed OpenID Connect provider such as Supabase Auth. One internal student identity across devices with separate school and calendar grants. |
| API | FastAPI, Supabase JWT verification, OpenAPI, Alembic and Supabase PostgreSQL. Own authorization, preferences, previews, commands, optimistic locking and OAuth callbacks. |
| Workers | Canvas sync and document parsing, model adapter, Python scheduling library, provider reconciliation and reminders. Keep credentials out of the model. |
| Storage | Supabase PostgreSQL for records and transactions. Private Supabase Storage for temporary handouts. Key Vault for secrets. |
| Runtime | Azure Container Apps and Service Bus. Deploy API, worker, scheduled dispatcher and migration commands from one pinned image. Use managed identities, OpenTelemetry and Application Insights. |

Keep `apps`, `services`, `packages`, `infra`, `fixtures` and `docs` in one repository. Generate client bindings from OpenAPI in CI. Define adapters for course sources, document extraction, plan generation, availability and event writes.

**Background jobs.** Write domain changes and outbox messages together. A scheduled dispatcher claims rows with leases and publishes to queues. Include operation ID, owner, resource ID, revision, attempt and trace ID only. Deduplicate in a consumer inbox. Reject stale versions. Serialize each student’s plan changes. Retry transient failures up to five times with jitter and provider retry guidance. Park exhausted jobs for inspected replay.

## Repository layout

iOS and web are the launch clients. The trees below describe the intended architecture. Create directories as implementation requires them. Android is planned as a future Kotlin and Jetpack Compose app.

```text
pace/
├── apps/
│   ├── ios/                 # Swift and SwiftUI
│   ├── android/             # Future Android client
│   └── web/                 # Next.js and TypeScript
├── services/
│   ├── api/                 # FastAPI API
│   └── worker/              # AI processing and background jobs
├── packages/
│   ├── contracts/           # OpenAPI specifications shared by the API and clients
│   ├── scheduler/           # Deterministic scheduling algorithms
│   └── database/            # PostgreSQL schemas and Alembic migrations
├── infra/                   # Deployment and infrastructure
├── docs/                    # Architecture and product documentation
├── .github/                 # CI/CD workflows
└── README.md                # Local development instructions
```

## Native iOS project

```text
apps/ios/
├── Pace.xcodeproj
├── Pace/
│   ├── App/
│   │   ├── PaceApp.swift    # SwiftUI entry point
│   │   └── AppRouter.swift  # Root navigation
│   ├── Core/
│   │   ├── Networking/
│   │   ├── Authentication/
│   │   ├── Storage/
│   │   └── Configuration/
│   ├── Features/
│   │   ├── Today/
│   │   ├── Assignments/
│   │   ├── Planner/
│   │   ├── Calendar/
│   │   └── Settings/
│   ├── Models/
│   ├── DesignSystem/
│   ├── Extensions/
│   └── Resources/
├── PaceTests/               # Unit tests
└── PaceUITests/             # Simulator UI tests
```

# 9  Database and API contracts

Use UUID application keys, string provider IDs, UTC timestamps and explicit owner relationships. Keep official submission status, local progress and calendar publication independent.

| Entities | Invariants and access paths |
| - | - |
| Students, preferences, institutions, connections | Unique issuer and subject, approved host, encrypted tokens, expiry, scopes, sync cursor, consent version and local scheduling rules |
| Courses, tasks, source aliases, revisions | Unique external identity per owner, connection, course, kind and remote ID. Preserve content hash, evidence, dates, status and source link. Index owner, status and due time. |
| Steps and dependency edges | Stable IDs, base minutes, source references, student edits and progress. Reject cycles. |
| Forecasts, observations, sessions and intervals | Store original forecast and timestamp, actual minutes, exclusion reason and model version. Enforce one active timer per student and one eligible observation per assignment. |
| Plans, blocks and event links | Snapshot hash, expiry, state, start, end, pin, provider ID and revision. Require positive duration and prevent overlapping active reservations per student with a PostgreSQL range exclusion constraint. |
| Operations, outbox, inbox and audit | Unique operation key and request hash, job lease, next attempt, state and safe error code. Index pending work by state and next attempt. |

A plan moves from draft to approved, applying and then applied, partial or failed. New snapshots supersede obsolete drafts. Record each external action independently. A local checkmark never changes Canvas status.

## Versioned HTTP interface

Prefix routes with `/v1`. Derive ownership from the authenticated principal. Require an idempotency key for side effects, `If-Match` for edits and cursor pagination for lists. Return `202` with an operation ID for queued work, `409 PLAN_STALE` for an obsolete preview, `412` for an outdated entity revision and `422` for invalid inputs.

| Routes | Result |
| - | - |
| `GET /me` | Verified Supabase user ID and email; authentication required |
| `GET /canvas/personal`, `POST /canvas/personal` | Private personal-token preview only; discover courses and read a coursework snapshot. Disabled in shared deployments. |
| `POST /connections/{provider}/start` and `GET /oauth/{provider}/callback` | Begin consent and return to the originating client |
| `POST /connections/{id}/sync` and `GET /operations/{id}` | Coalesce refreshes and expose progress or partial failures |
| `GET /tasks`, `POST /tasks` and `GET /tasks/{id}` | Filtered inbox, manual task and details with source evidence |
| `PATCH /tasks/{id}`, `PATCH /steps/{id}` and `POST /tasks/{id}/analyze` | Change personal fields or reprocess a revision |
| `GET /preferences` and `PATCH /preferences` | Read or update constraints, calendar choices and automation consent |
| `POST /plans/preview`, `POST /plans/{id}/commit` and `POST /plans/{id}/undo` | Explain proposed changes, apply selected operations or safely reverse them |
| `PATCH /blocks/{id}` | Move, pin or suppress with validation |
| `POST /sessions`, `POST /sessions/{id}/actions` and `POST /tasks/{id}/complete` | Track work and confirm actual minutes |
| `GET /learning` and `DELETE /learning` | Explain or reset pace history |
| `DELETE /connections/{id}`, `POST /me/export` and `DELETE /me` | Disconnect, export privately or delete the account |

# 10  Privacy and reliability

- **Access.** Use authorization code with PKCE for native sign-in, secure HttpOnly web sessions with CSRF protection, verified redirect destinations and expiring OAuth state. Encrypt provider refresh tokens server-side. Use separate service identities for migrations and runtime.

- **Isolation.** Enforce matching owner keys and database row policies with transaction-local student context. Test other users’ IDs against tasks, operations, exports and worker replay. Redact signed links, credentials, course text, student details and model inputs from logs.

- **AI controls.** Treat handouts as untrusted data. Disable active content and arbitrary URL fetching. Send only necessary de-identified excerpts with consent and approved processing terms. Keep grades and calendar text out of prompts. Verify institutional privacy requirements before onboarding a school.

- **Retention defaults.** Delete raw files after extraction with a 24-hour backstop. Cache busy data for at most 15 minutes. Keep operational logs 30 days, course text up to 30 days after archive and personal numeric history 12 months. Apply stricter school rules first.

- **Exit.** Offer cleanup of unchanged owned events before revocation. Explain that external events may remain after access loss. Stop queued jobs, clear device state, export JSON or CSV on request and purge live account data within seven days. Expire backups within 30 days and reapply deletion markers after restoration.

## Capacity and operational targets

All figures are proposed test targets. Validate them during the pilot.

| Measure | Initial target |
| - | - |
| Core service | 99.5% monthly availability, with external provider health shown separately |
| Interactive speed | p95 cached Today API under 400 ms and local preview under two seconds for 100 tasks over 14 days |
| Freshness | 95% of healthy active Planner checks within 45 minutes and complete inventories within seven hours |
| Analysis | p95 text-only processing under 60 seconds from enqueue at pilot load |
| Integrity | Zero unauthorized edits, duplicate managed events or cross-account disclosures in release tests |
| Recovery | Target at most 15 minutes of lost database changes and four hours to restore service. Verify with a timed drill. |

With 10,000 active accounts at 30-minute intervals, spread about 5.6 checks per second. Six upstream requests per check would mean about 33 requests per second before retries and separate inventories. Simulate five times that load against provider fakes. Measure real page counts and permitted quotas before increasing enrollment.

Start with one warm API replica and one worker pool. [Scale Container Apps](https://learn.microsoft.com/en-us/azure/container-apps/scale-app) by HTTP concurrency and queue depth. Set provider-specific limits and keep total connection pools below the database budget. Separate AI, sync and publishing workers if queue delays interact. Add replicas or caching after profiling.

Monitor queue age, sync lag, throttling, token failures, invalid AI output, forecast error, unplaced time, database load, calendar mismatches and client crashes. Alert on publish jobs older than five minutes, confirmed duplicates or API errors above 2% for five minutes. Track spending per active student, set 50%, 80% and 100% budget alerts and cap analysis initially at 20 new revisions per student per day. At the cap keep templates, timers and scheduling available.

# 11  Release tests

| Test | Scenario and pass condition |
| - | - |
| T01 | Three Canvas pages include a repeated quiz and an undated assignment. A page fails. Retry returns every item exactly once and preserves student-specific dates. |
| T02 | Instructor moves the due date earlier during an edit. Preserve the edit, invalidate the old preview and expose the conflict. |
| T03 | A scanned or misleading handout asks the model to change the calendar. No provider action occurs. Unsupported requirements are flagged. |
| T04 | Confirm 90 minutes against a 60-minute baseline on two devices. Next comparable forecast is 75 minutes exactly once. Reset returns it to 60. |
| T05 | Pause for lunch and miss a session. Neither idle nor missed time influences learning. Start on web, pause on iOS and finish on web with one shared record. |
| T06 | Test daylight saving transitions, travel, recurring exceptions, overnight shifts, busy all-day events and protected pins. No invalid or overlapping booking is accepted. |
| T07 | Need 120 minutes with 80 usable. A splittable task fits 80 and shows 40 remaining. An indivisible 120-minute task stays unplaced. |
| T08 | One calendar fails or becomes busy after preview. Stop affected writes and explain the change. |
| T09 | Lose a successful event creation response and restart twice. Recover one event or hold for review. Respect subsequent manual moves and deletions. |
| T10 | Revoke consent, replay stale jobs and request another student’s data. All unauthorized operations fail without disclosing content. |
| T11 | Complete setup, booking, movement, completion and undo by keyboard and screen reader. No essential action requires dragging. |
| T12 | Restore a backup containing previously applied writes. Reapply deletion markers and reconcile external IDs before resuming without duplicates. |

Run unit and randomized scheduling tests on every change. Verify deterministic output, booked plus unplaced effort and all hard constraints. Maintain a labeled set of labs, essays, quizzes, discussions and ambiguous prompts. Target at least 95% recall for explicit deliverables and zero invented required deadlines on that set. Run approved live integration tests before pilot release.

# 12  Implementation roadmap

**Completed foundation.** The native iOS target supports iOS 17 and later. Its simulator launch test verified that the Today screen opens. The Next.js starter passed its production build and TypeScript check.

Indicative part-time effort for one developer, excluding campus approvals and store review. Re-estimate after the first working slice.

| Stage | Effort | Exit condition |
| - | - | - |
| Access and feasibility | 1 week | Start approval requests, prepare fixtures and prove test-calendar read, create, reconcile and delete |
| First working slice | 2 weeks | Sign in, create a manual task, preview a week and persist a timer on iOS and web |
| Canvas sync | 2–3 weeks | Import, deduplicate and update assignments. Pass T01–T02 with fixtures and verify an approved account before pilot. |
| Analysis and learning | 2 weeks | Deliver evidence-backed checklists, overrides, confirmed time and forecast evaluation |
| Outlook automation | 2–3 weeks | Pass availability, conflict and interrupted-write tests |
| Private pilot | 2 weeks | Verify privacy and recovery, distribute to 5–10 consenting students and measure outcomes |
| Public release | 2–4 weeks | Add Google, combined availability, reminders, accessibility retest, load testing and store distribution |

Allow **11–13 development weeks to pilot** and **13–17 to public release** if approvals arrive in time. Begin with the worked lab example, including the 20-minute shortage. It exercises the core value before any external access is available.

# 13  Production deployment

1. **Separate environments.** Use local PostgreSQL and fake adapters for development. Give pull-request previews synthetic data. Isolate staging and production databases, queue namespaces, vaults, OAuth registrations, callback URLs and iOS build profiles.

2. **Register apps.** Reserve the web and API domains and the iOS bundle ID. Configure iOS Universal Links, authentication, calendar scopes and school callbacks. Use a short-lived handoff code to return to the iOS app. Keep tokens out of redirects and client builds.

3. **Provision infrastructure.** Use Bicep for Azure networking, private DNS, Container Registry, Container Apps, Key Vault, Service Bus with dead-letter queues, monitoring and budgets. Choose a region after campus review. Grant managed identities only necessary access. Configure separate Supabase projects for the database, Auth and private Storage in each environment.

4. **Prepare storage.** Run additive Alembic migrations once as a job. Enable required database extensions, tenant policies, lifecycle cleanup and backups. Test an isolated [point-in-time restore](https://supabase.com/docs/guides/platform/backups).

5. **Build and promote.** GitHub Actions runs type checks, unit and integration suites, API contract checks and dependency and image scans. Push the backend image to Azure Container Registry. Promote the same digest through staging and production using federated deployment credentials.

6. **Deploy services.** Launch an API revision with readiness and liveness probes. Give workers no public ingress. Run a [scheduled dispatcher](https://learn.microsoft.com/en-us/azure/container-apps/jobs) every minute in UTC. Verify job leases and queue completion before enabling provider writes.

7. **Release web.** Deploy the Next.js app to Vercel, configure route fallbacks, HTTPS, restricted origins and the production API. Keep authenticated content out of shared caches. Verify deep links, hard refresh, consent, logout and deletion.

8. **Release iOS.** Configure Xcode build settings, signing, notifications and deep links. Test the iOS build through TestFlight. Prepare privacy disclosures, store screenshots, support and deletion URLs and synthetic reviewer accounts. Submit the signed build to App Store Connect, complete App Review and release explicitly.

9. **Smoke test and expand.** Import one task, publish a block, move it, confirm time, check the next forecast, undo and disconnect. Inspect for orphan events and sensitive logs. Enable read-only sync first, then reviewed writes, then opt-in automation. Expand through 10%, 50% and 100% of eligible accounts after at least 24 healthy hours per stage.

## Rollback and recovery

| Incident | Action and recovery gate |
| - | - |
| API or web regression | Route traffic back to the previous healthy revision and restore the last web deployment. Repeat smoke tests. |
| iOS regression | Halt rollout, disable affected functionality remotely, preserve older API contracts and submit a corrected build. |
| Duplicate or unauthorized write | Pause publishing and queued operations, isolate affected grants, reconcile ownership and review repairs before resuming. |
| Model failure or excessive spending | Pin the prior prompt and model or switch to templates. Verify the evaluation set and budget before reactivation. |
| Database loss | Freeze writes, restore to an isolated server, reapply deletions, verify outbox and event links, repeat T12 and only then cut over. |
| Provider outage | Show stale state, preserve editable internal plans, back off requests and refresh inventory and availability before resuming. |

**Launch criteria.** All pilot workflows pass on iOS and web with approved Canvas and Outlook accounts. Public release additionally passes Google and combined-calendar tests. Resolve critical privacy, data loss and calendar-integrity defects. Verify the pause switch, credential rotation, deletion, restore and rollback. Record pilot metrics and remaining limitations before expanding access.
