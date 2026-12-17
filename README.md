# Pace

AI-powered academic planner that turns Canvas assignments into actionable steps, estimates effort, and schedules study sessions around your availability.

## Development

Open `apps/ios/Pace.xcodeproj` in Xcode, select the Pace scheme and an iOS 17 or newer simulator, and press Run. Use Product → Test to run the launch test.

For the Next.js client, run `npm ci` and `npm run dev` from `apps/web`.

## Repository layout

Consult the [architecture plan](<docs/Pace - Canvas Study Planner Requirements and Deployment Plan.md#repository-layout>) before adding directories. Create each directory when its first implementation file is needed.

### Personal Canvas testing

In the web client, choose **Import with a personal API key** during setup or under **Settings → Canvas LMS**. Use your own access token with `canvas.txstate.edu` or your school's `*.instructure.com` host. Pace reads the selected courses' assignments into this browser's Inbox. The token is used during import and never saved by Pace.

The importer is enabled in development. For a single-user production preview, set `PACE_PERSONAL_CANVAS_IMPORT=1` on the server. Canvas requires OAuth for shared deployments.
