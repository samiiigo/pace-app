import { setupStorageKey, type CanvasConnection, type CanvasCourseUpdate, type CanvasKind, type CanvasSubmissionStatus, type SetupData } from "./setup-data";

export type Profile = { name: string; institution: string };
type Hours = { start: string; end: string };
export type Preferences = {
  zone: string;
  study: Hours | null;
  quiet: Hours | null;
  duration: number;
  break: number;
  cap: number;
  buffer: number;
};
export type Step = { id: string; title: string; done: boolean; minutes?: number };
export type Assignment = {
  guide?: import("./study").StudyGuide;
  notes?: string;
  id: string;
  title: string;
  course: string;
  instructions: string;
  due: number | null;
  estimate: number | null;
  steps: Step[];
  done: boolean;
  canvas?: { url: string; submitted: boolean; kind?: CanvasKind; submissionStatus?: CanvasSubmissionStatus; courseId?: string; sourceIds?: string[] };
};
export type Session = {
  id: string;
  assignmentId: string;
  start: number;
  minutes: number;
  pinned: boolean;
  done: boolean;
};
export type Target = {
  assignmentId: string;
  assignment: string;
  course: string;
  title: string;
  minutes: number | null;
  sessionId?: string;
  stepId?: string;
};
export type Focus = {
  target: Target;
  runningSince: number | null;
  elapsed: number;
  confirmation?: { seconds: number; resume: boolean };
};
export type Effort = Target & { id: string; loggedAt: number; actualMinutes: number; measuredSeconds: number | null };
export type Workspace = {
  ready: boolean;
  profile: Profile;
  preferences: Preferences;
  assignments: Assignment[];
  sessions: Session[];
  activeFocus: Focus | null;
  effort: Effort[];
  import: CanvasConnection | null;
  appearance: "system" | "light" | "dark";
  privateTitles: boolean;
  reminders: boolean;
  reminded: Record<string, number>;
};

export const workspaceKey = "pace.workspace.v1";
export const defaultStudyHours = { start: "08:00", end: "21:00" };
export const defaultQuietHours = { start: "22:00", end: "07:00" };
const minute = 60_000;

export function newWorkspace(): Workspace {
  return {
    ready: false, profile: { name: "", institution: "" },
    preferences: { zone: "", study: null, quiet: null, duration: 30, break: 0, cap: 180, buffer: 120 },
    assignments: [], sessions: [], activeFocus: null, effort: [], import: null,
    appearance: "system", privateTitles: true, reminders: false, reminded: {},
  };
}

export function importCanvas(workspace: Workspace, canvas: NonNullable<SetupData["canvas"]>): Workspace {
  if (workspace.import && (workspace.import.host !== canvas.host ||
      (workspace.import.accountId && workspace.import.accountId !== canvas.accountId))) {
    throw new Error("Use the original Canvas account or remove its import before switching accounts.");
  }
  const assignments = new Map(workspace.assignments.map(item => [item.id, item]));
  const aliases = new Map<string, string>();
  for (const item of workspace.assignments) {
    if (item.canvas) for (const source of [item.id, ...(item.canvas.sourceIds ?? [])]) aliases.set(source, item.id);
  }
  for (const item of canvas.assignments) {
    const sourceIds = new Set([item.id, ...(item.sourceIds ?? [])]);
    const matchingId = [...sourceIds].map(source => aliases.get(source)).find(Boolean);
    const previous = assignments.get(item.id) ?? (matchingId ? assignments.get(matchingId) : undefined);
    const localId = previous?.id ?? item.id;
    const retainedSources = [...new Set([...sourceIds, ...(previous?.canvas?.sourceIds ?? [])])];
    for (const source of retainedSources) aliases.set(source, localId);
    const next: Assignment = {
      id: localId, title: item.title, course: item.course,
      notes: previous?.notes,
      guide: previous?.title === item.title && (item.instructions ?? previous.instructions) === previous.instructions
        ? previous.guide : undefined,
      due: item.dueAt && Number.isFinite(Date.parse(item.dueAt)) ? Date.parse(item.dueAt) : null,
      instructions: item.instructions ?? previous?.instructions ?? "", steps: previous?.steps ?? [],
      estimate: previous?.estimate ?? null, done: previous?.done ?? item.submitted,
      canvas: {
        url: item.url, submitted: item.submitted, kind: item.kind, submissionStatus: item.submissionStatus, courseId: item.courseId,
        sourceIds: retainedSources,
      },
    };
    // Keep unchanged records reference-stable; do not rewrite or re-render
    // coursework just because Canvas returned the same source fields.
    const unchanged = previous && previous.title === next.title && previous.course === next.course &&
      previous.due === next.due && previous.instructions === next.instructions &&
      JSON.stringify(previous.canvas) === JSON.stringify(next.canvas);
    assignments.set(localId, unchanged ? previous : next);
  }
  const connection: CanvasConnection = {
    host: canvas.host, importedAt: canvas.importedAt,
    accountId: canvas.accountId ?? workspace.import?.accountId,
    courseIds: canvas.courseIds ?? workspace.import?.courseIds,
    courses: canvas.courses ?? workspace.import?.courses,
    warnings: canvas.warnings,
  };
  return { ...workspace, assignments: [...assignments.values()], import: connection };
}

export function mergeCanvasCourse(workspace: Workspace, update: CanvasCourseUpdate): Workspace {
  const connection = workspace.import;
  if (!connection || update.host !== connection.host || update.accountId !== connection.accountId ||
      !connection.courseIds?.includes(update.courseId) ||
      update.assignments.some(item => item.courseId !== update.courseId)) {
    throw new Error("Canvas returned unexpected course data. Retry the sync.");
  }
  const next = importCanvas(workspace, { ...connection, assignments: update.assignments });
  if (next.assignments.length === workspace.assignments.length &&
      next.assignments.every((item, index) => item === workspace.assignments[index])) return workspace;
  // A completed course is safe to merge, but only a successful full refresh
  // may change the selected courses, sync timestamp, or warning metadata.
  return { ...next, import: connection };
}

export function scopedWorkspaceKey(accountId?: string) {
  return accountId ? `${workspaceKey}.account.${accountId}` : workspaceKey;
}

export function loadWorkspace(accountId?: string): Workspace {
  const saved = localStorage.getItem(scopedWorkspaceKey(accountId));
  if (saved) {
    const workspace = JSON.parse(saved);
    if (!workspace || typeof workspace.ready !== "boolean" || !workspace.preferences ||
        !Array.isArray(workspace.assignments) || !Array.isArray(workspace.sessions)) {
      throw new Error("Invalid saved workspace");
    }
    return workspace;
  }
  // Never import an existing anonymous workspace into a signed-in account.
  if (accountId) return newWorkspace();
  const previous = localStorage.getItem(setupStorageKey);
  const workspace = newWorkspace();
  if (!previous) return workspace;
  const legacy: SetupData = JSON.parse(previous);
  const { start, end, cap, buffer } = legacy.preferences;
  const migrated = { ...workspace, ready: true, preferences: { ...workspace.preferences, study: { start, end }, cap, buffer } };
  return legacy.canvas ? importCanvas(migrated, legacy.canvas) : migrated;
}

export function formatDate(at: number, zone: string, options: Intl.DateTimeFormatOptions) {
  return new Intl.DateTimeFormat(undefined, { ...options, timeZone: zone || undefined }).format(at);
}

const wallFormatters = new Map<string, Intl.DateTimeFormat>();

export function wallTime(at: number, zone: string) {
  let formatter = wallFormatters.get(zone);
  if (!formatter) {
    formatter = new Intl.DateTimeFormat("en-CA", {
      timeZone: zone || undefined, year: "numeric", month: "2-digit", day: "2-digit",
      hour: "2-digit", minute: "2-digit", hourCycle: "h23",
    });
    wallFormatters.set(zone, formatter);
  }
  const parts = formatter.formatToParts(at);
  const part = (name: Intl.DateTimeFormatPartTypes) => parts.find(value => value.type === name)?.value;
  return `${part("year")}-${part("month")}-${part("day")}T${part("hour")}:${part("minute")}`;
}

export function parseWall(value: string, zone: string, original?: number | null) {
  if (original != null && wallTime(original, zone) === value) return original;
  const utc = Date.parse(value + "Z");
  if (!Number.isFinite(utc)) return null;
  // Probe both offsets around a daylight saving transition. Prefer the earlier occurrence.
  const offsets = [-1, 1].map(day => {
    const probe = utc + day * 1440 * minute;
    return Date.parse(wallTime(probe, zone) + "Z") - probe;
  });
  return offsets.map(offset => utc - offset).sort((a, b) => a - b)
    .find(time => wallTime(time, zone) === value) ?? null;
}

export function dateKey(at: number, zone: string) {
  return wallTime(at, zone).slice(0, 10);
}

// Use UTC only for arithmetic on date labels, independent of daylight saving.
export function shiftDay(day: string, delta: number) {
  return new Date(Date.parse(day) + delta * 1440 * minute).toISOString().slice(0, 10);
}

export const dayLabel = (day: string, options: Intl.DateTimeFormatOptions) => formatDate(Date.parse(day), "UTC", options);
export const fullDay = { weekday: "long", month: "short", day: "numeric" } as const;
export const dateTime = { dateStyle: "medium", timeStyle: "short" } as const;
export const endsAt = (session: Session) => session.start + session.minutes * minute;

export function sessionTime(session: Session, zone: string) {
  const formatter = new Intl.DateTimeFormat(undefined, { timeZone: zone || undefined, timeStyle: "short" });
  return formatter.formatRange(session.start, endsAt(session));
}

export function selectedAssignments(workspace: Workspace) {
  const selected = workspace.import?.courseIds;
  if (!selected) return workspace.assignments;
  return workspace.assignments.filter(item => {
    if (!item.canvas) return true;
    const courseId = item.canvas.courseId ?? item.id.split(":")[1];
    return !courseId || selected.includes(courseId);
  });
}

export function activeSessions(workspace: Workspace) {
  const available = new Set(selectedAssignments(workspace).filter(item => !item.done).map(item => item.id));
  return workspace.sessions.filter(session => available.has(session.assignmentId)).sort((a, b) => a.start - b.start);
}

export function sessionChecks(draft: Session, workspace: Workspace, assignment: Assignment) {
  const { preferences } = workspace;
  const others = activeSessions(workspace).filter(session => session.id !== draft.id);
  const end = endsAt(draft);
  const overlaps = (gap: number) => others.some(item => item.start < end + gap && endsAt(item) + gap > draft.start);
  const conflict = overlaps(0);
  const sameDay = dateKey(draft.start, preferences.zone);
  const dailyMinutes = others.filter(item => dateKey(item.start, preferences.zone) === sameDay)
    .reduce((sum, item) => sum + item.minutes, draft.minutes);
  const occupied = new Set<string>();
  for (let time = Math.floor(draft.start / minute) * minute; time < end; time += minute) {
    occupied.add(wallTime(time, preferences.zone).slice(11));
  }
  function inside(time: string, hours: Hours) {
    if (hours.start === hours.end) return true;
    return hours.start < hours.end
      ? hours.start <= time && time < hours.end
      : hours.start <= time || time < hours.end;
  }
  const { study, quiet } = preferences;
  const warnings: string[] = [];
  if (assignment.due !== null && end > assignment.due) warnings.push("Ends after the deadline");
  else if (assignment.due !== null && assignment.due - end < preferences.buffer * minute) warnings.push("Ends inside your deadline buffer");
  if (dailyMinutes > preferences.cap) warnings.push(`${dailyMinutes} min planned exceeds your daily limit of ${preferences.cap} min.`);
  if (study && [...occupied].some(time => !inside(time, study))) warnings.push("Falls outside your study hours");
  if (quiet && [...occupied].some(time => inside(time, quiet))) warnings.push("Falls during your quiet hours");
  if (!conflict && preferences.break > 0 && overlaps(preferences.break * minute)) warnings.push("Leaves less than your preferred break between sessions");
  return { conflict, warnings };
}

export function elapsedSeconds(focus: Focus, now: number) {
  return Math.floor((focus.elapsed + (focus.runningSince === null ? 0 : Math.max(0, now - focus.runningSince))) / 1000);
}

export function pauseFocus(focus: Focus, now: number): Focus {
  return {
    ...focus, runningSince: null,
    elapsed: focus.elapsed + (focus.runningSince === null ? 0 : Math.max(0, now - focus.runningSince)),
  };
}
