# Pace design system

Pace adapts the supplied Briefly design guide to academic planning. This is a layout prototype with local sample data, not a live Canvas integration.

## Shared visual language

- Light canvas: #F2F2F7; dark canvas: #000000.
- Grouped surfaces: #FFFFFF (light) and #1C1C1E (dark).
- Elevated dark controls: #2C2C2E. Subtle inset dividers separate related rows.
- Primary blue: #007AFF (light) and #0A84FF (dark). Course accents distinguish subject areas using both icons and labels.
- Native system type, 36-point main headings, 22-point section headings, compact secondary information.
- Shared screen gutter 20 on mobile; spacing based on 4, 8, 16, 24, 32, 48; grouped cards use a 24-point radius.
- System, Light, and Dark appearance choices.
- Desktop navigation is a sidebar; mobile and native iOS use a rounded bottom navigation pill.

## Screen layout

Today: date and week selector, next action with duration and official due time, a prominent focus action, grouped sessions, progress and plan status.

Inbox: assignments with local incomplete/completed filters and assignment details.
Week: compact date selector and agenda; the prototype has a single populated day.
Settings: appearance and connection status.
Assignment detail: course, deadline, effort estimate, action plan and focus action.
Focus: elapsed time with pause/resume/end. Ending the timer does not submit a Canvas assignment.

## Prototype constraints

The sample week is December 14–20, 2026. Completion is local UI state only; focus timing is an in-memory demonstration. No external data is fetched, calendar events are not published, and no real submission status is changed. Production wiring will use the API contracts and scheduling architecture in the requirements plan.
