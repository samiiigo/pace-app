# Pace — UI/UX Requirements

**Version:** 1.0  
**Status:** Proposed design specification  
**Platforms:** Native iOS (SwiftUI), Web (Next.js), future Android (Jetpack Compose)  
**Scope:** Visual design system, navigation, responsive layouts, screen behavior, accessibility and UI acceptance criteria.

This document adapts the supplied Briefly `design.md` to Pace's academic planning workflow. It is the design source of truth for future UI development. The [product and deployment requirements](<Pace - Canvas Study Planner Requirements and Deployment Plan.md>) remain authoritative for functional behavior, security, scheduling and integrations. The current iOS and web implementations are retained as prototypes; their limitations do not restrict these requirements.

## 1. Product experience

Pace turns coursework into actionable steps, estimates effort, and schedules study sessions around a student's availability.

The interface must answer three questions immediately: **What should I do next? How long will it take? When will I finish?**

### Design principles

- **Action first:** emphasize the next concrete action, not a dashboard full of metrics.
- **Calm and native:** grouped cards, restrained color, familiar controls, generous spacing and readable typography.
- **Progress without pressure:** show workload, remaining time and realistic warnings; avoid shame, artificial urgency and streak pressure.
- **Transparent recommendations:** distinguish AI suggestions, student edits, official Canvas deadlines, estimates and calendar commitments.
- **Student control:** provide review, editing, confirmation and safe undo before consequential changes.
- **Cross-platform consistency:** retain the same information hierarchy and terminology while using appropriate native controls on each platform.

### Scope and priority

| Priority | Interface scope |
| --- | --- |
| P0 — private pilot | Today, Inbox, Assignment Detail, Week, Focus, Setup, Settings, Activity; manual mode; light/dark support; loading, empty and error states |
| P1 — public release | More calendar integrations, enhanced editing and filtering, push preferences, estimate history and cross-device continuity |
| Future | Native Android, widgets, advanced personalization, conversational replanning |

Do not present unavailable integrations as functional. Demo fixtures must be labeled as sample data.

## 2. Information architecture

### Primary destinations

| Tab | Icon concept | Purpose |
| --- | --- | --- |
| Today | Checkmark square | Next action, today's sessions, workload and urgent conflicts |
| Inbox | Tray | All coursework and items requiring review |
| Week | Calendar | Weekly availability and study plan |
| Settings | Gear | Connections, preferences, privacy and appearance |

Activity is accessible through a labeled header action or Settings row. Assignment details open from any assignment or study session. Focus is a contextual screen launched from Today, an assignment or a session, rather than an additional permanent tab.

### Platform navigation

- **iOS:** native navigation stack with large titles, Back behavior and a floating blurred bottom navigation pill. Selected items show a blue icon, caption and tinted rounded backing. Keep focus actions thumb-reachable without covering the navigation or safe area.
- **Desktop web:** persistent left sidebar with the selected destination highlighted. Use a details pane, dedicated route or accessible modal depending on the task. Browser Back, direct URLs and keyboard navigation must work.
- **Mobile web:** compact bottom navigation pill and a single-column scroll layout.
- **Future Android:** a full-width bottom navigation bar, platform-native back behavior, Material/Compose surface conventions and touch feedback.

### Proposed route map

| Web route | Destination |
| --- | --- |
| / | Today |
| /inbox | Inbox |
| /assignments/:id | Assignment detail |
| /week | Weekly planner |
| /focus | Focus session |
| /activity | Activity and sync |
| /settings | Settings |
| /settings/appearance | Appearance |
| /settings/connections | Connections |
| /settings/planning | Planning preferences |
| /settings/privacy | Learning and data controls |
| /setup | Onboarding |

Production routes should support deep links. The existing prototype may use local navigation state.

## 3. Visual design system

### 3.1 Colors and surfaces

Support System, Light and Dark modes. Consume semantic tokens rather than hardcoding colors in feature screens.

| Role | Token | Light | Dark |
| --- | --- | --- | --- |
| Screen canvas | background | #F2F2F7 | #000000 |
| Grouped rows and cards | card | #FFFFFF | #1C1C1E |
| Elevated surfaces | surfaceElevated | #FFFFFF | #2C2C2E |
| Hairline separator | border | #C6C6C8 | #38383A |
| Primary text | textPrimary | #000000 | #FFFFFF |
| Readable secondary text | textSecondary | #636366 | #AEAEB2 |
| Decorative metadata | subtext | #98989E | #98989E |
| Primary accent | primary | #007AFF | #0A84FF |
| Higher-contrast blue text | primaryContrast | #005FCC | #70B7FF |
| Selected backing | primaryTint | #E7F2FF | #163455 |
| Solid action fill | actionFill | #0064D2 | #0759B5 |
| Text on solid action | onAction | #FFFFFF | #FFFFFF |
| Success | success | #237A3B | #78D592 |
| Warning | warning | #9A5800 | #FFC473 |
| Destructive / overdue | danger | #D70015 | #FF453A |
| Reading body | bodyText | #3C3C43 | #E3E3E3 |

The neutral and accent palette comes from the provided design guide. Additional contrast and status tokens are proposed for Pace; verify actual combinations against accessibility requirements. Decorative subtext must not carry essential information.

**Semantic usage**

- Blue: navigation, focus start, selection, confirmation and editable plans.
- Green: completed local work and successful synchronization.
- Orange: approaching deadlines, insufficient time or review required.
- Red: overdue assignments, actual errors and destructive controls.
- Gray: busy, archived, unavailable or undated items.

Course accents are independent of status colors. Suggested accents are blue, purple, teal, orange and green. Always display course identity in text; do not use color as the only identifier.

### 3.2 Typography

Use SF Pro on native iOS, the system UI font stack on web and Roboto on future Android. Respect dynamic text sizing.

| Element | Nominal size | Weight |
| --- | --- | --- |
| Main screen title | 36 | Bold |
| Next-action title | 24–28 | Bold |
| Section heading | 22 | Bold |
| Assignment/session row title | 18 | Semibold |
| Body and instructions | 15–17 | Regular |
| Metadata and group labels | 14 | Medium |
| Bottom tab caption | 10 iOS / 11 Android | Medium |
| Focus timer | 48–64 | Semibold, tabular numerals |

Allow titles and essential deadlines to wrap. Truncate only if the full information is available in a detail view or accessible label. Avoid excessive uppercase text and decorative copy.

### 3.3 Spacing and radii

| Token | Value |
| --- | --- |
| Spacing scale | 4, 8, 16, 24, 32, 48 |
| Mobile screen gutter | 20 |
| Desktop screen gutter | 32–48 |
| Row padding | 16 |
| Card padding | 16–24 |
| Small radius | 8 |
| Control radius | 12–16 |
| Card radius | 24 |
| Pill radius | Fully rounded |

Values are logical points/dp on mobile and CSS pixels on web.

Group related rows inside one rounded card instead of creating a separate card for each. Inset dividers to align with the text, leaving the icon column clear. Reserve shadows for floating menus, sheets and truly elevated surfaces. Keep the canvas visually quiet.

### 3.4 Icons and controls

- SF Symbols on iOS; one consistent outline icon family on web; Material symbols or equivalent on Android.
- Typical icon: 20–24 units. Circular header action: 22-unit icon in a 44-unit target.
- Use at least 44pt touch targets on iOS, 48dp on Android and 44px for primary touch controls on web.
- Buttons must have default, pressed, focused, disabled, loading and destructive states.
- Every icon-only control must have an action-specific accessibility label.
- Use restrained animation and honor reduced-motion preferences.

## 4. Responsive layout

| Viewport | Layout |
| --- | --- |
| Narrow web (up to 719px) | Single column, 20px gutter, compact agenda, bottom navigation |
| Medium web (720–1199px) | Adaptive single or two columns; sidebar where space permits |
| Wide web (1200px+) | Sidebar, centered workspace, two-column Today, seven-day Week grid and details pane |
| Native iPhone | Single-column scroll, floating tabs and safe-area-aware controls |
| Native iPad | Adaptive regular-width split view or sidebar |
| Future Android | Compact agenda, native bottom bar; adaptive larger-screen layout |

The breakpoints are proposed design defaults. Reflow based on actual available space. Avoid horizontal scrolling except inside an explicitly labeled calendar grid.

## 5. Screen requirements

Wireframes describe information hierarchy, not exact pixel measurements. Example data is illustrative.

### UI-01 — Onboarding

**Goal:** get a student to a useful plan quickly.

1. Welcome and sign in.
2. Select institution and connect Canvas (or choose manual mode).
3. Select courses.
4. Connect calendar (Outlook first for the TXST pilot; additional providers later).
5. Confirm time zone, study hours, quiet hours, breaks, daily cap and deadline buffer.
6. Review preferences and open Today.

Use a progress indicator for multi-step setup, one primary action per step and safe Back navigation. Explain permission requests. Do not ask for Canvas passwords or pasted tokens. Allow optional integrations to be skipped and connected later.

### UI-02 — Today

**Goal:** start the appropriate next step within seconds.

```text
Today                                     [Activity]
Wednesday, December 16
[ Mon 14 | Tue 15 | Wed 16 | Thu 17 | Fri 18 | ... ]

Up next
+------------------------------------------------+
| [Course icon] CS 3398                   50 min |
| Implement the starter code                    |
| Software Engineering · Lab 4                  |
| Due tomorrow at 11:59 PM                      |
| Scheduled 9:00–9:50 AM                        |
| [ Start focus ]       [ View assignment ]    |
+------------------------------------------------+

Today's sessions                       View week
+------------------------------------------------+
| ( ) 9:00 AM     Implement starter code        |
|     CS 3398 · 50 min                        > |
|------------------------------------------------|
| ( ) 11:30 AM    Review practice problems      |
|     MATH 3376 · 45 min                      > |
+------------------------------------------------+

Daily progress
[ 45 / 125 min                         36% ]
[ ==========------------------------------ ]

Plan status
[ ! 20 min unscheduled · Review plan ]
[ Last synced 2 min ago ]

       [ Today | Inbox | Week | Settings ]
```

- Show local date and a seven-day strip; distinguish today's date, selected date and days containing sessions.
- Lead with the next incomplete actionable step, course, assignment, estimated remaining duration, official deadline and scheduled time when available.
- Provide one-tap Start focus and assignment detail access.
- Sort today's sessions chronologically; show action, course, time, duration and local completion.
- Display planned completed and remaining workload; distinguish actual recorded effort when shown.
- Show specific conflicts, unplaced minutes and affected deadlines. Never imply a plan fits if it does not.
- Display last successful sync, pending updates and offline/manual modes.
- On desktop, put the next action and agenda in the main column and daily progress and plan status in the side column.
- In empty states distinguish no assignments, no scheduled time and no connection; offer the appropriate action.

### UI-03 — Inbox

**Goal:** inspect and organize coursework requiring attention.

```text
Inbox                                    [+ Add]
[ Search assignments                            ]
[ All | Due soon | Needs review | Completed ]

Due soon
[Course] Assignment title                Due date
         3 steps · 75 min                      >

Needs review
[ ! ] Source instructions changed              >

Upcoming
[Course] Assignment title                Due date
```

- Search and filter by course, due date, overdue, unscheduled, incomplete instructions, completed, ignored and changed.
- Default order: overdue and urgent, due soon, then upcoming.
- Each row displays title, course, official due date or No due date, plan state and estimate when available.
- Separate Canvas submission status from local progress.
- Support manual add, edit, ignore, reopen and safe undo.
- Do not rely solely on swipe or hover for actions.
- Highlight changed instructions, unavailable attachments and stale analysis.
- Empty search results provide an explanation and Clear filters.

### UI-04 — Assignment detail

**Goal:** make the AI-proposed action plan understandable, editable and verifiable.

```text
< Inbox                                     [More]
CS 3398 · Software Engineering
Lab 4
Due Thu, Dec 17, 11:59 PM
[ Open in Canvas ]         Canvas: Not submitted

Estimated effort
75–100 min                 80% scheduled
[ Edit estimate ]          [ Why this estimate? ]

Action plan                                Edit
[x] Read assignment prompt                10 min
[ ] Implement code                        50 min
[ ] Run tests                             25 min
[ ] Verify and submit                     15 min

Required deliverables
[ ] Source code
[ ] PDF with results

Scheduled sessions
Wed 9:00–9:50 AM
Thu 1:00–1:40 PM

[ Start next step ]         [ Review plan ]
```

- Show course, title, official due date/time, original Canvas link, Canvas submission status and separate Pace progress.
- Show an estimate or range as appropriate; explain baseline, personalization, uncertainty and user override.
- Display steps, dependencies, deliverables, file formats and available evidence.
- Support editing steps, ordering subject to dependencies, duration overrides and local completion; preserve original instructions and AI suggestions.
- When source instructions change, show the changed content and affected steps; preserve user edits and progress.
- Clearly distinguish proposed and published study sessions.
- Local completion does not submit coursework. Explicitly label external Canvas navigation.
- Sanitize untrusted assignment HTML before rendering.

### UI-05 — Week / planner

**Goal:** safely place study sessions around availability and before deadlines.

Mobile: compact date strip with agenda for the selected day. Desktop: seven-day calendar grid with time axis, readable events, current-time marker and selected-session details pane.

```text
Week                              [Today] [<] [>]
December 14–20
             Mon   Tue   Wed   Thu   Fri   Sat   Sun
8:00                     Busy
9:00                     Study
10:00
11:00                    Study

[ Unscheduled: 20 min ]       [ Review plan ]
Legend: Busy · Proposed · Published · Pinned
```

- Distinguish available time, external busy events, proposed sessions, published sessions, pinned sessions and conflicts using text, icons and color.
- Session detail includes task, course, start/end, duration and publication status.
- Provide day/week navigation and an agenda alternative.
- Support supported move, resize, pin and delete operations for Pace-managed blocks; provide a keyboard-accessible time picker instead of requiring drag-and-drop.
- Never move unrelated calendar events.
- Show additions, removals and moves before publishing; require review unless explicitly permitted by automation preferences.
- If publishing is stale, failed or partially successful, preserve confirmed events, identify actual outcomes and offer recovery.
- Show unplaced minutes and affected deadlines with specific recovery choices.

### UI-06 — Focus

**Goal:** track actual work without distraction.

```text
[Close]                                  Focus

                [Course icon]
          Implement the starter code
              CS 3398 · Lab 4

                  Focusing
                  00:24:08
               50 min planned

                  [ Pause ]
                [ End session ]
```

- Lead with action, course/assignment and elapsed time in large tabular numerals.
- Provide Start, Pause, Resume, End and manual time entry.
- Keep active focus accessible while navigating; do not allow a second independent timer if one is already active.
- At end, display measured versus planned time and let the student confirm or correct actual effort and optionally complete the local step.
- Ending a timer never marks Canvas coursework submitted.
- Support accurate timing across backgrounding, interruption and device changes when backend support is available.
- Label offline/queued changes. Only confirmed, eligible observations update personalized estimates.

### UI-07 — Settings

**Goal:** make preferences and privacy controls discoverable.

| Group | Required items |
| --- | --- |
| Account | Profile, institution, sign out |
| Appearance | System, Light, Dark |
| Connections | Canvas and calendar accounts, permissions, sync, reconnect/disconnect |
| Planning | Time zone, available hours, quiet hours, breaks, daily cap, deadline buffer |
| Automation | Opt-in booking, per-course rules, destination calendar, private titles |
| Notifications | Study reminders, deadlines, review and conflict alerts |
| Learning | Personalization controls, estimate explanation and recorded effort |
| Privacy and data | Data export, connected-data controls, account deletion |

Use grouped navigation rows for subpages, standard switches for binary choices and radio/check states for exclusive options. Confirm consequential actions. Explain whether a disconnect affects existing calendar events; do not imply deletion unless separately requested and confirmed.

### UI-08 — Activity and sync

**Goal:** explain system actions and offer appropriate recovery.

- Group events by date; display timestamp, affected assignment/session, event type and concise explanation.
- Use Pending, Synced, Failed, Needs review and Partially applied status labels.
- Display source changes, deadline changes, plan revisions, calendar publishing, errors and retry/undo eligibility.
- Offer Retry for retryable failures, Review for conflicts and Reconnect for revoked access.
- Do not expose raw tokens, internal exceptions or unnecessary private calendar details.

## 6. Shared components

| Component | Required behavior |
| --- | --- |
| Screen header | Title, date/context, optional labeled action |
| Primary button | Clear verb; loading, disabled and focused states |
| Circular icon button | 44-unit target, 22-unit icon, accessible label |
| Navigation tab | Icon and caption, selected state announced |
| Group card | Adaptive surface, 24 radius, inset separators |
| Assignment row | Course, title, official deadline, plan state, detail affordance |
| Session row | Time, duration, action, course, local completion |
| Next-action card | Course, actionable title, due time, duration, focus CTA |
| Date strip | Seven days, selected date, today marker and session indicators |
| Progress | Readable numeric value and total with visual bar or ring |
| Status indicator | Icon, text label and actionable explanation |
| Course chip | Course identity and optional accent/filter state |
| Focus timer | Tabular elapsed time and controls |
| Sheet/dialog | Clear close/back, focus management and safe dismissal |
| Empty/error state | Context-specific explanation and useful recovery action |
| Undo notice | Describe reversible change; expose Undo if supported |

Build reusable primitives and semantic tokens, then compose feature-specific interfaces. Prefer standard platform controls when they meet the requirements.

## 7. Interaction and data states

| State | Required behavior |
| --- | --- |
| Initial loading | Layout-preserving skeleton or accessible progress indicator |
| Refreshing | Retain useful previous data; show unobtrusive progress |
| Empty | Explain the specific situation and next action |
| Partial data | Label missing sources; preserve known information |
| Offline/stale | Last successful sync, queued changes; no calendar publishing |
| Analysis pending | Retain source information and allow manual editing |
| Needs review | Explain why and provide review action |
| Error | Human-readable explanation, retry or recovery, retain local edits |
| Success | Report only confirmed outcomes |
| Conflict | Affected time/deadline and safe alternatives |
| Destructive | Confirm consequences; offer undo only when reversible |

Do not replace all cached data with a spinner during refresh. Failed sync must not erase assignments or report successful completion. Distinguish pending operations from successful ones.

## 8. Accessibility and localization

Target WCAG 2.2 AA on web and comparable native accessibility.

- At least 4.5:1 contrast for ordinary text; 3:1 for large text and applicable non-text indicators.
- Visible keyboard focus, meaningful labels, semantic headings, navigation landmarks and logical reading order.
- Support VoiceOver and future TalkBack; announce selected controls and meaningful status changes.
- Core operations must work without hover, swipe, drag or color perception.
- Support Dynamic Type, browser zoom to 200%, readable wrapping and reduced motion.
- Modal dialogs manage focus, support Escape when safe and restore focus to their triggering control.
- Use local date/number formats and explicit time zones when necessary. Use full dates when relative labels could be ambiguous.
- Do not communicate urgency solely with red or calendar status solely with color.
- Timers must be accessible without announcing every second.

## 9. Implementation guidance

### iOS — SwiftUI

Keep feature-specific views under `apps/ios/Pace/Features/` and introduce shared tokens/components under `DesignSystem/` when needed. Prefer native navigation, safe-area insets, Dynamic Type, SF Symbols and semantic system appearance colors. Feature views consume application state rather than making scheduling decisions.

### Web — Next.js and TypeScript

Use reusable UI primitives and CSS custom properties for semantic theme tokens. Use responsive grid/flex layouts, semantic HTML, accessible controls, routes and browser history. Keep presentation state separate from authoritative server data.

### Future Android — Jetpack Compose

Use Material 3 semantic theme roles, Compose navigation, dp/sp sizing, native touch feedback and accessibility semantics. Match information hierarchy and behavior instead of copying iOS control geometry.

### Shared design-to-engineering rules

- Create directories and abstractions as implementation requires them.
- Do not duplicate scheduling calculations or AI interpretation across clients.
- Reuse API contracts for task, session, estimate and status semantics.
- Respect system appearance and persist appearance choice.
- Use clearly labeled synthetic data until integrations are available.
- Keep source status, local progress and calendar publication independent.
- Maintain fixtures for light/dark, empty, long titles, errors, offline, conflicts and large text.

## 10. UI acceptance criteria

| ID | Requirement |
| --- | --- |
| UI-AC-01 | Today shows next action, course, effort, official deadline, scheduled time and a direct focus action. |
| UI-AC-02 | Primary navigation works and Back restores appropriate context. |
| UI-AC-03 | Inbox filters, empty results and assignment detail preserve course and deadline information. |
| UI-AC-04 | Local completion and Canvas submission are distinct. |
| UI-AC-05 | Week distinguishes proposed, published, pinned, busy and conflict states and supports non-drag editing. |
| UI-AC-06 | Focus supports pause, resume, end and effort confirmation without submitting coursework. |
| UI-AC-07 | System, Light and Dark modes render legible text and controls on all screens. |
| UI-AC-08 | Offline, conflict, failed sync, stale and partial publish states explain recovery. |
| UI-AC-09 | Narrow layouts respect safe areas; desktop provides appropriate columns and a calendar grid. |
| UI-AC-10 | Key flows work with keyboard, screen readers, increased text sizing and reduced motion. |
| UI-AC-11 | Long titles, missing deadlines, overlapping events and unavailable connections remain understandable. |
| UI-AC-12 | The app distinguishes demos, recommendations, pending operations and confirmed provider outcomes. |

Test representative iPhone sizes, regular-width/tablet layouts, mobile browsers and current desktop browsers before pilot release. Verify all supported appearance and interaction states. These criteria describe intended production behavior; the existing prototype need not satisfy every criterion today.
