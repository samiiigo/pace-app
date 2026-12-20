import type { SettingsScreenName } from "./components/settings";

export const settingsScreens = {
  profile: "Profile & account",
  connections: "Canvas & Outlook",
  preferences: "Study preferences",
  reminders: "Study reminders",
} as const satisfies Record<string, SettingsScreenName>;

type SettingsSlug = keyof typeof settingsScreens;
export type Tab = "Today" | "Inbox" | "Week" | "Settings";
export const tabPaths = { Today: "/today", Inbox: "/inbox", Week: "/week", Settings: "/settings" } as const;

type Route =
  | { kind: "tab"; tab: Tab; day?: string; singleDay?: boolean }
  | { kind: "assignment"; tab: "Today" | "Inbox" | "Week"; id: string; session?: string; back: string }
  | { kind: "activity"; tab: "Today" | "Settings"; back: string }
  | { kind: "settings"; tab: "Settings"; screen: SettingsScreenName }
  | { kind: "focus"; back: string }
  | { kind: "setup"; next: string };

export type PaceRoute = Route & { href: string };
export type Query = Record<string, string | string[] | undefined>;

export function withQuery(path: string, fields: Record<string, string | undefined>) {
  const query = new URLSearchParams();
  for (const [name, value] of Object.entries(fields)) if (value) query.set(name, value);
  return query.size ? `${path}?${query}` : path;
}

export function settingsPath(screen: SettingsScreenName) {
  const slug = (Object.keys(settingsScreens) as SettingsSlug[]).find(key => settingsScreens[key] === screen)!;
  return `/settings/${slug}`;
}

export function weekPath(day?: string, singleDay = false) {
  return withQuery(tabPaths.Week, { day, view: singleDay ? "day" : undefined });
}

export function assignmentPath(id: string, session?: string, from?: string) {
  return withQuery(`/inbox/${encodeURIComponent(id)}`, { session, from: from === "/inbox" ? undefined : from });
}

function assignmentId(segment: string) {
  try {
    // Next's catch-all params can still be URL-encoded. Canvas IDs contain
    // colons, whereas the workspace always stores the original identifier.
    const id = decodeURIComponent(segment);
    if (/%3a/i.test(id)) {
      // Recover older detail links that accidentally encoded a Canvas ID twice.
      const legacyId = decodeURIComponent(id);
      if (/^[\w.-]+:\d+:(?:(?:quiz|discussion):)?\d+$/.test(legacyId)) return legacyId;
    }
    return id;
  } catch {
    return undefined;
  }
}

function asDate(value?: string) {
  if (!value || !/^\d{4}-\d{2}-\d{2}$/.test(value)) return undefined;
  const timestamp = Date.parse(value);
  return Number.isFinite(timestamp) && new Date(timestamp).toISOString().slice(0, 10) === value ? value : undefined;
}

function relativeURL(value?: string) {
  if (!value?.startsWith("/") || /^\/[/\\]/.test(value)) return undefined;
  try {
    const base = "https://pace.invalid";
    const url = new URL(value, base);
    return url.origin === base ? url : undefined;
  } catch {
    return undefined;
  }
}

function returnPath(value: string | undefined, allowed: RegExp, fallback: string) {
  const url = relativeURL(value);
  return url && allowed.test(url.pathname) ? url.pathname + url.search : fallback;
}

export function resolveRoute(segments: string[], query: Query): PaceRoute | undefined {
  const value = (key: string) => typeof query[key] === "string" ? query[key] : undefined;
  const [page, child] = segments;
  if (segments.length > 2) return undefined;
  if (child) {
    if (page === "inbox") {
      const id = assignmentId(child);
      if (!id) return undefined;
      const session = value("session");
      const back = returnPath(value("from"), /^\/(today|inbox|week)$/, "/inbox");
      const tab = back.startsWith("/today") ? "Today" : back.startsWith("/week") ? "Week" : "Inbox";
      return { kind: "assignment", id, session, tab, back, href: assignmentPath(id, session, back) };
    }
    if (page === "settings" && Object.hasOwn(settingsScreens, child)) {
      const screen = settingsScreens[child as SettingsSlug];
      return { kind: "settings", tab: "Settings", screen, href: settingsPath(screen) };
    }
    return undefined;
  }
  if (page === "week") {
    const day = asDate(value("day"));
    const singleDay = !!day && value("view") === "day";
    return { kind: "tab", tab: "Week", day, singleDay, href: weekPath(day, singleDay) };
  }
  const tab = (Object.keys(tabPaths) as Tab[]).find(name => tabPaths[name] === `/${page}`);
  if (tab) return { kind: "tab", tab, href: tabPaths[tab] };
  if (page === "activity") {
    const fromSettings = value("from") === "settings";
    return { kind: "activity", tab: fromSettings ? "Settings" : "Today", back: fromSettings ? "/settings" : "/today",
      href: withQuery("/activity", { from: fromSettings ? "settings" : undefined }) };
  }
  if (page === "focus") {
    const back = returnPath(value("from"), /^\/(today|week|settings|inbox(?:\/[^/]+)?)$/, "/today");
    return { kind: "focus", back, href: withQuery("/focus", { from: back === "/today" ? undefined : back }) };
  }
  if (page === "setup") {
    const next = returnPath(value("next"), /^\/(today|inbox(?:\/[^/]+)?|week|activity|focus|settings(?:\/(?:profile|connections|preferences|reminders))?)$/, "/today");
    return { kind: "setup", next, href: "/setup" };
  }
  return undefined;
}
