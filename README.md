# Pace

AI-powered academic planner that turns Canvas assignments into actionable steps, estimates effort, and schedules study sessions around your availability.

## Development

Open `apps/ios/Pace.xcodeproj` in Xcode, select the Pace scheme and an iOS 17 or newer simulator, and press Run. Use Product → Test to run the UI test suite.

For the Next.js client, run `npm ci` and `npm run dev` from `apps/web`.

## Repository layout

Consult the [architecture plan](<docs/Pace - Canvas Study Planner Requirements and Deployment Plan.md#repository-layout>) before adding directories. Create each directory when its first implementation file is needed.

### Personal Canvas testing

In the web client, choose **Import with a personal API key** during setup or under **Settings → Canvas & Outlook**. Use your own access token with `canvas.txstate.edu` or your school's `*.instructure.com` host. Pace reads the selected courses' assignments into this browser's Inbox. The token is used during import and never saved by Pace.

The importer is enabled in development. For a single-user production preview, set `PACE_PERSONAL_CANVAS_IMPORT=1` on the server. Canvas requires OAuth for shared deployments.

### Web planner

Complete setup, then use Inbox to add or import assignments, edit estimates and steps, and schedule study time. Today and Week show the active plan. Focus keeps running or paused time across reloads, and saved effort appears in Activity. Settings manages your local profile, appearance, study preferences, reminders, JSON export, and workspace reset.

The main web routes are `/today`, `/inbox`, `/week`, `/settings`, `/activity`, `/focus`, and `/setup`. Assignment details use `/inbox/[id]`, and Settings has subpages for profile, connections, preferences, and reminders. Add `?day=2026-12-17&view=day` to the Week route to link to a specific day.

Pace saves the web workspace in the current browser. Study reminders work while the web app is open. Outlook and production Canvas connections require the configured services described below.

### iOS planner

On first launch, finish the four-step setup and choose **Open Today**. Go to **Open Inbox → Add** to enter coursework. Save an assignment, open it, then choose **Schedule session**. Today shows the next unfinished session. Week lets you mark a session done or open its assignment to edit the time. Marking an assignment complete in Pace hides it from the active schedule and leaves Canvas unchanged. Reopen it from the Completed filter.

Under **Settings → Study preferences**, choose a planning time zone, study and quiet hours, preferred breaks, session duration, daily limit and deadline buffer. The duration applies when an assignment has no estimate. Session editing flags preference violations and blocks overlap. Today and Week both support marking scheduled work complete. Active and paused Focus sessions survive relaunch.

Use **Settings → Profile & account** to update the local display name and institution. Export a copy from Settings before erasing the workspace if you want to keep it. Erasing returns Pace to onboarding.

The local plan lives in a protected JSON file in Application Support. On first load, Pace reads previous manual assignments, edits and effort from UserDefaults. Settings exports a readable JSON copy with ISO 8601 dates. Treat exports as private student data.

### iOS personal import preview

For single-user testing, run the web development server and add `PACE_API_BASE_URL=http://127.0.0.1:3000` under **Product → Scheme → Edit Scheme → Run → Arguments → Environment Variables** in Xcode for the iOS simulator. Use the port printed by Next.js. On a device use your own trusted HTTPS server. Set the base URL only, without `/api/canvas`. Keep credentials out of scheme files.

In a Debug build, open **Settings → Canvas & Outlook → Import Canvas assignments**. The client sends the site and token to the configured server to load courses, then sends the selected course IDs to the same endpoint. Imports update matching IDs and retain local progress, edits and schedules. Missing assignments are kept. Use one account per local workspace. This is a one-time import with no background refresh or calendar writes.

Release builds omit the token flow. Production integration still requires the authenticated Pace API, account-scoped storage, OAuth, revision handling and synchronization described in the architecture plan. The personal preview does not implement those services.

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
