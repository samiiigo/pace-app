"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useEffect, useRef } from "react";
import { activeSessions, dateKey, newWorkspace, selectedAssignments, type Assignment, type Session, type Target, type Workspace } from "../planner";
import { disconnectCanvas } from "../canvas-client";
import { assignmentPath, settingsPath, tabPaths, weekPath, withQuery, type PaceRoute, type Tab } from "../routes";
import { ActivityScreen } from "./activity";
import { AssignmentDetail, focusTarget } from "./assignment";
import { FocusScreen } from "./focus";
import { Icon, type IconName } from "./icons";
import { Inbox, Today, Week } from "./planning";
import { SettingsDetail, SettingsScreen } from "./settings";
import { Setup } from "./setup";
import { AccountMenu } from "./account-menu";
import { defaultInboxFilters, useWorkspace } from "./workspace";

const tabs: { name: Tab; icon: IconName }[] = [
  { name: "Today", icon: "today" }, { name: "Inbox", icon: "inbox" },
  { name: "Week", icon: "calendar" }, { name: "Settings", icon: "settings" },
];

export function PaceScreen({ route }: { route: PaceRoute }) {
  const router = useRouter();
  const resetting = useRef(false);
  const { workspace, now, storageError, reminder, dismissReminder, inboxFilters, setInboxFilters, commit, canvasSync, refreshCanvas, applyCanvas, cancelCanvasRefresh } = useWorkspace();

  const ready = workspace?.ready;
  useEffect(() => {
    if (ready === undefined || (resetting.current && route.kind !== "setup")) return;
    if (!ready && route.kind !== "setup") {
      router.replace(withQuery("/setup", { next: route.href === "/today" ? undefined : route.href }));
    } else if (ready && route.kind === "setup") {
      router.replace(route.next);
    }
  }, [ready, route, router]);

  const storageStatus = storageError && <p className="notice" role="alert">{storageError}</p>;
  if (!workspace || !now) return null;
  if (route.kind === "setup") {
    return workspace.ready ? null : <>{storageStatus}<Setup onFinish={value => commit(() => value)} finishLabel={route.next === "/today" ? "Open Today" : "Open planner"} /></>;
  }
  if (!workspace.ready) return null;

  const visibleWorkspace = { ...workspace, assignments: selectedAssignments(workspace) };
  // Routine refreshes run quietly; only problems requiring attention appear here.
  const syncStatus = (canvasSync.status === "error" || canvasSync.status === "reconnect") && (
    <div className="notice split" role="alert">
      <span>{canvasSync.message}</span>
      {canvasSync.status === "reconnect" ? <Link href={settingsPath("Canvas & Outlook")}>Review connection</Link> :
        canvasSync.status === "error" ? <button className="text-button" onClick={() => void refreshCanvas()}>Retry</button> : null}
    </div>
  );
  const zone = workspace.preferences.zone;
  const today = dateKey(now, zone);
  const sessions = activeSessions(workspace);
  const detail = route.kind === "assignment" ? workspace.assignments.find(value => value.id === route.id) : undefined;
  const navigate = (name: Tab) => router.push(tabPaths[name]);
  const open = (id: string, session?: string) => router.push(assignmentPath(id, session, route.href));
  const openFocus = () => router.push(withQuery("/focus", { from: route.href === "/today" ? undefined : route.href }));
  const closeFocus = () => router.replace(route.kind === "focus" ? route.back : "/today");
  const back = () => router.replace("back" in route ? route.back : "/settings");
  const activity = () => router.push(withQuery("/activity", { from: route.kind === "tab" && route.tab === "Settings" ? "settings" : undefined }));

  function update(changes: Partial<Workspace>) { commit(value => ({ ...value, ...changes })); }
  function saveAssignment(item: Assignment) {
    commit(value => ({
      ...value, assignments: value.assignments.some(assignment => assignment.id === item.id)
        ? value.assignments.map(assignment => assignment.id === item.id ? item : assignment)
        : [...value.assignments, item],
    }));
  }
  function saveSession(session: Session) {
    commit(value => ({ ...value, sessions: [...value.sessions.filter(item => item.id !== session.id), session] }));
  }
  function toggleSession(id: string) {
    commit(value => ({ ...value, sessions: value.sessions.map(item => item.id === id ? { ...item, done: !item.done } : item) }));
  }
  function removeSession(id: string) {
    commit(value => {
      const reminded = { ...value.reminded };
      delete reminded[id];
      return { ...value, reminded, sessions: value.sessions.filter(item => item.id !== id) };
    });
  }
  function startFocus(target: Target) {
    commit(value => value.activeFocus ? value : { ...value, activeFocus: { target, runningSince: Date.now(), elapsed: 0 } });
    openFocus();
  }
  function saveEffort(actualMinutes: number, measuredSeconds: number | null) {
    commit(value => {
      if (!value.activeFocus) return value;
      const entry = { ...value.activeFocus.target, id: crypto.randomUUID(), actualMinutes, measuredSeconds, loggedAt: Date.now() };
      return { ...value, activeFocus: null, effort: [entry, ...value.effort] };
    });
    closeFocus();
  }
  async function reset() {
    if (workspace?.import) {
      cancelCanvasRefresh();
      await disconnectCanvas();
    }
    resetting.current = true;
    commit(() => newWorkspace());
    setInboxFilters(defaultInboxFilters);
    dismissReminder();
    router.replace("/setup");
  }
  async function removeImport() {
    cancelCanvasRefresh();
    await disconnectCanvas();
    commit(value => {
      const assignments = value.assignments.filter(item => !item.canvas);
      const valid = new Set(assignments.map(item => item.id));
      const remaining = value.sessions.filter(session => valid.has(session.assignmentId));
      const focus = value.activeFocus;
      return {
        ...value, assignments, sessions: remaining, import: null,
        reminded: Object.fromEntries(remaining.flatMap(item => value.reminded[item.id] === undefined ? [] : [[item.id, value.reminded[item.id]]])),
        activeFocus: focus && valid.has(focus.target.assignmentId) ? focus : null,
      };
    });
  }

  const focus = workspace.activeFocus;
  if (route.kind === "focus") return <main className="standalone">
    {storageStatus}
    {focus
      ? <FocusScreen item={workspace.assignments.find(value => value.id === focus.target.assignmentId)} focus={focus} change={activeFocus => update({ activeFocus })} save={saveEffort} close={closeFocus} />
      : <div className="stack"><h1>Focus</h1><p className="muted">No active Focus session.</p>
        <Link className="secondary-button" href={route.back} replace>Back to planner</Link></div>}
  </main>;

  const { tab } = route;
  const subpage = route.kind !== "tab";
  return <div className="app-shell">
    <aside className="sidebar">
      <div className="brand"><span className="brand-mark"><Icon name="clock" width={20} height={20} /></span><span className="brand-copy"><strong>Pace</strong><small>Study Planner</small></span></div>
      <nav aria-label="Main navigation">{tabs.map(item => <Link key={item.name} href={tabPaths[item.name]}
        aria-current={tab === item.name && route.kind !== "activity" ? "page" : undefined} className={tab === item.name && route.kind !== "activity" ? "nav-item active" : "nav-item"}>
        <Icon name={item.icon} />{item.name}
      </Link>)}</nav>
      <div className="sidebar-bottom">
        <Link className={route.kind === "activity" ? "sidebar-activity active" : "sidebar-activity"} href="/activity" aria-current={route.kind === "activity" ? "page" : undefined}>
          <Icon name="history" width={18} height={18} />Activity &amp; Sync
        </Link>
        <AccountMenu key={route.href} profile={workspace.profile} />
      </div>
    </aside>
    <main className={route.kind === "activity" ? "workspace workspace-activity" : route.kind === "settings" ? "workspace workspace-settings-detail" : "workspace"}>
      {storageStatus}
      {!(route.kind === "settings" && route.screen === "Canvas & Outlook") && syncStatus}
      {reminder && <div className="notice split" role="status">{reminder}<button className="round-button" aria-label="Dismiss reminder" onClick={dismissReminder}><Icon name="close" /></button></div>}
      {route.kind === "activity" ? <ActivityScreen workspace={workspace} today={today} onBack={back} />
        : route.kind === "settings" ? <SettingsDetail key={route.screen} screen={route.screen} workspace={workspace}
          update={update} back={back} reset={reset} onImport={applyCanvas} removeImport={removeImport} />
        : route.kind === "assignment" ? (detail ? <AssignmentDetail key={detail.id} item={detail} workspace={workspace}
          back={back} selectedSession={route.session} update={saveAssignment} saveSession={saveSession} removeSession={removeSession}
          focus={startFocus} plan={date => router.push(weekPath(dateKey(date, zone)))} />
          : <div className="stack"><button className="text-button back-button" onClick={back}><Icon name="chevron" width={16} />Back</button>
            {canvasSync.status === "syncing" ? <p role="status">Looking for this assignment in Canvas…</p> : <p>This assignment is not in your saved coursework. Return to the Inbox to find it.</p>}</div>)
        : <>
          {tab === "Today" && <Today workspace={visibleWorkspace} sessions={sessions} today={today} open={open} toggle={toggleSession}
            inbox={() => navigate("Inbox")} week={() => navigate("Week")} activity={activity}
            focus={session => { const item = workspace.assignments.find(value => value.id === session.assignmentId); if (item) startFocus(focusTarget(item, session)); }} />}
          {tab === "Inbox" && <Inbox workspace={visibleWorkspace} today={today} open={open} save={saveAssignment} filters={inboxFilters} setFilters={setInboxFilters} />}
          {tab === "Week" && <Week day={route.day || today} singleDay={!!route.singleDay} today={today} workspace={visibleWorkspace} saveSession={saveSession} removeSession={removeSession}
            selectDay={(day, singleDay) => router.replace(weekPath(day, singleDay), { scroll: false })}
            sessions={sessions} assignments={visibleWorkspace.assignments} zone={zone} open={open} toggle={toggleSession} />}
          {tab === "Settings" && <SettingsScreen workspace={workspace} update={update} activity={activity} open={screen => router.push(settingsPath(screen))} />}
        </>}
      {focus && !subpage && <button className="focus-bar" onClick={openFocus}><Icon name="clock" />
        <span><strong>Return to Focus</strong><small className="settings-detail muted">{focus.target.title} · {focus.runningSince === null ? "Paused" : "Focusing"}</small></span>
        <Icon name="chevron" width={16} />
      </button>}
    </main>
    <nav hidden={subpage} className="mobile-nav" aria-label="Main navigation">{tabs.map(item => <Link key={item.name} href={tabPaths[item.name]}
      className={tab === item.name ? "mobile-tab active" : "mobile-tab"} aria-current={tab === item.name ? "page" : undefined}>
      <Icon name={item.icon} /><span>{item.name}</span></Link>)}<AccountMenu key={route.href} profile={workspace.profile} compact /></nav>
  </div>;
}
