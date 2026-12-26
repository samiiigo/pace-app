# Pace

AI-powered academic planner that turns Canvas assignments into actionable steps, estimates effort, and schedules study sessions around your availability.

## Run web and API with Docker

With Docker running and Compose 2.24 or newer, run this from the repository root.

```sh
docker compose up --build -d --wait
```

Open [Pace](http://127.0.0.1:3000) or the [API docs](http://127.0.0.1:8000/docs).
Both ports are bound to loopback. The web container runs the production Next.js build,
so the development-only preview login is hidden.

For sign-in, copy `services/api/.env.example` to `services/api/.env` if needed, then
set `SUPABASE_PUBLISHABLE_KEY` there. See the [authentication setup guide](docs/authentication.md)
for provider and redirect settings. Run `docker compose up -d --wait` again after
editing the file. Only the API receives these settings. Compose builds the web
client with the browser-facing API origin on port 8000.

Use `docker compose logs -f` to follow both services and `docker compose down`
to stop them.

## Development

Open `apps/ios/Pace.xcodeproj` in Xcode, select the Pace scheme and an iOS 17 or newer simulator, and press Run. Use Product → Test to run the UI test suite.

For the Next.js client, run `npm ci` and `npm run dev` from `apps/web`.

The centralized Rust API service is in [services/api](services/api/README.md). It validates Supabase Auth access tokens for iOS, web and future Android clients. Run it separately on port 8000. Web and iOS clients support email/password, Google and Microsoft sign-in through the centralized Rust API service. See the [authentication setup guide](docs/authentication.md) to configure live sign-in. Planner data remains local and is separated by signed-in account. Canvas credentials are independent of Pace sign-in.

### AI study plans

To enable **Plan with AI** on web and iOS, add `OPENROUTER_API_KEY` to
`services/api/.env` and restart the API. See [OpenRouter setup and data sharing](services/api/README.md#assignment-planning-with-openrouter).

## Repository layout

Consult the [architecture plan](<docs/Pace - Canvas Study Planner Requirements and Deployment Plan.md#repository-layout>) before adding directories. Create each directory when its first implementation file is needed.

### Personal Canvas testing

Run the [Rust API service](services/api/README.md) on port 8000 and enable
`PACE_PERSONAL_CANVAS_IMPORT=1` in its local ignored `.env`. Keep the flag off
on public/shared deployments. In web setup or **Settings → Canvas & Outlook**,
choose **Continue to local preview** on the development login screen, then **Connect Canvas**. Use your own Texas State Canvas access token
and select active courses. Web sync automatically refreshes each page reload.
Pace imports instructions, deadlines, assignments, quizzes, discussions and
submission status into the existing Inbox, while retaining local study work.
Configure the API’s private `PACE_CANVAS_CONNECTION_KEY` as described in the
integration guide to remember the web connection in an encrypted HttpOnly cookie.
Use **Manage courses** to change selections or **Reconnect Canvas**
to replace an expired token. Existing imports need one reconnection. The iOS
Debug preview continues to use manual token entry.

See the [Canvas integration guide](docs/canvas-integration.md) for setup,
supported features, limits and how to obtain a scoped OAuth developer key from IT.
The [production Canvas sync architecture](docs/canvas-sync-architecture.md)
describes the optional database cache, durable queue, API and independent workers.

### Web planner

Complete setup, then use Inbox to add or import assignments, edit estimates and steps, and schedule study time. Today and Week show the active plan. Focus keeps running or paused time across reloads, and saved effort appears in Activity. Settings manages your local profile, appearance, study preferences, reminders, JSON export, and workspace reset.

The main web routes are `/today`, `/inbox`, `/week`, `/settings`, `/activity`, `/focus`, and `/setup`. Assignment details use `/inbox/[id]`, and Settings has subpages for profile, connections, preferences, and reminders. Add `?day=2026-12-17&view=day` to the Week route to link to a specific day.

Pace saves the web workspace in the current browser. Study reminders work while the web app is open. Outlook and production Canvas connections require the configured services described below.

### iOS planner

On first launch, sign in or choose the Debug-only local preview, then finish the four-step setup and choose **Open Today**. Go to **Open Inbox → Add** to enter coursework. Save an assignment, open it, then choose **Schedule session**. Today shows the next unfinished session. Week lets you mark a session done or open its assignment to edit the time. Marking an assignment complete in Pace hides it from the active schedule and leaves Canvas unchanged. Reopen it from the Completed filter.

Under **Settings → Study preferences**, choose a planning time zone, study and quiet hours, preferred breaks, session duration, daily limit and deadline buffer. The duration applies when an assignment has no estimate. Session editing flags preference violations and blocks overlap. Today and Week both support marking scheduled work complete. Active and paused Focus sessions survive relaunch.

Use **Settings → Profile & account** to update the local display name and institution. Export a copy from Settings before erasing the workspace if you want to keep it. Erasing returns Pace to onboarding.

The local plan lives in a protected JSON file in Application Support. On first load, Pace reads previous manual assignments, edits and effort from UserDefaults. Settings exports a readable JSON copy with ISO 8601 dates. Treat exports as private student data.

### iOS personal import preview

Run the Rust API locally on port 8000. With the Debug iOS simulator, open
**Continue to local preview**, then **Settings → Canvas & Outlook → Import Canvas coursework**. The simulator
defaults to the local API. To override, add `PACE_API_BASE_URL` under
**Product → Scheme → Edit Scheme → Run → Arguments → Environment Variables**
with the trusted API base origin only. A physical device requires a trusted HTTPS
server. Keep credentials out of scheme files.

Refresh with the same Canvas account to update source data without losing
estimates, steps, sessions or recorded effort. For the preview, imported data
remains on the device; credentials are not stored. Release builds omit the token
flow. The account-scoped source-cache and background-sync foundation is implemented;
institution-approved OAuth and authenticated client integration are still pending.

### iOS backend integration points

| Client flow | Server dependency |
| --- | --- |
| Setup and Profile & account | Identity, sign-in callback, authenticated profile, sign-out and account deletion |
| Canvas & Outlook | Provider consent, course and calendar selection, connection status, refresh and disconnect |
| Inbox and assignment details | Tasks, analysis results, edits, completion and source revisions |
| Today, Week and Focus | Plan preview and commit, session commands, effort and operation results |
| Settings and Activity | Preferences, authenticated export, sync history and retry |

The local workspace provides editable data for exercising these screens. Keep local workspace data separate from account-scoped data when adding sign-in. Provider and operation outcomes come from the authenticated API. The HTTP routes and concurrency behavior are defined in the [API contract](<docs/Pace - Canvas Study Planner Requirements and Deployment Plan.md#9--database-and-api-contracts>).

Study reminders are opt-in and use iOS notification permission. Pace schedules private reminders for upcoming sessions, then reconciles them when sessions change or the app becomes active.
