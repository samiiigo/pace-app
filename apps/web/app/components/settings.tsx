import { useState } from "react";
import type { Workspace } from "../planner";
import { Icon } from "./icons";
import { cleanProfile, PlanningEditor, ProfileFields } from "./preferences";
import { ImportForm } from "./setup";
import { Group, Modal } from "./ui";
import { useWorkspace } from "./workspace";
import { useAuth } from "./auth";

export type SettingsScreenName = "Profile & account" | "Canvas & Outlook" | "Study preferences" | "Study reminders";

function SettingLink({ title, detail, open, connected = false }: { title: string; detail: string; open: () => void; connected?: boolean }) {
  return <button className="settings-row" onClick={open}>
    <span>{title}<small className={connected ? "success-text settings-detail" : "muted settings-detail"}>{detail}</small></span><Icon className="muted" name="chevron" width={16} />
  </button>;
}

type SettingsProps = { workspace: Workspace; update: (change: Partial<Workspace>) => void };

export function SettingsScreen({ workspace, update, open, activity }: SettingsProps & {
  open: (screen: SettingsScreenName) => void; activity: () => void;
}) {
  const { canvasSync } = useWorkspace();
  const { user, preview } = useAuth();
  const connected = !!workspace.import && canvasSync.status !== "error" && canvasSync.status !== "reconnect";
  function exportWorkspace() {
    const url = URL.createObjectURL(new Blob([JSON.stringify(workspace, null, 2)], { type: "application/json" }));
    const link = document.createElement("a");
    link.href = url;
    link.download = "pace-data.json";
    link.click();
    window.setTimeout(() => URL.revokeObjectURL(url), 1000);
  }
  const { profile, preferences } = workspace;
  return <div className="stack settings-screen">
    <header className="split"><h1>Settings</h1><button className="secondary-button compact-button" onClick={activity}><Icon name="history" width={16} height={16} />Activity</button></header>
    <div className="settings-grid">
      <Group title="Account & appearance">
        <SettingLink title={profile.name || "Profile & account"} detail={user?.email || profile.institution || "Local workspace"} open={() => open("Profile & account")} />
        <label className="settings-row">Appearance
          <select className="appearance-select" value={workspace.appearance} onChange={e => update({ appearance: e.target.value as Workspace["appearance"] })}>
            <option value="system">System</option><option value="light">Light</option><option value="dark">Dark</option>
          </select>
        </label>
      </Group>
      <Group title="Connections">
        <SettingLink title="Canvas LMS" detail={!preview ? "Account linking unavailable" : !workspace.import ? "Connect Canvas" : canvasSync.status === "reconnect" ? "Reconnect required" :
          canvasSync.status === "error" ? "Sync paused" : "Connected"} connected={connected} open={() => open("Canvas & Outlook")} />
        <SettingLink title="Outlook Calendar" detail="Unavailable" open={() => open("Canvas & Outlook")} />
      </Group>
      <Group title="Planning & automation">
        <SettingLink title="Study hours & breaks" detail={`${preferences.study ? `${preferences.study.start}–${preferences.study.end}` : "Flexible hours"} · ${preferences.cap}m daily cap`} open={() => open("Study preferences")} />
        <SettingLink title="Deadline buffer" detail={`${preferences.buffer} minutes before due time`} open={() => open("Study preferences")} />
        <label className="settings-row"><span>Private calendar titles<small className="muted settings-detail">Publish as “Study session”</small></span>
          <input type="checkbox" checked={workspace.privateTitles} onChange={e => update({ privateTitles: e.target.checked })} />
        </label>
        <SettingLink title="Study reminders" detail={workspace.reminders ? "On" : "Off"} open={() => open("Study reminders")} />
        <div className="settings-row"><span>Calendar booking<small className="muted settings-detail">Available when calendar services are connected</small></span></div>
      </Group>
      <Group title="Learning & privacy">
        <div className="settings-row"><span>Personalized pace<small className="muted settings-detail">Unavailable in manual mode</small></span></div>
        <button className="settings-row" onClick={exportWorkspace}>Export my data (JSON)<Icon className="accent" name="download" width={20} height={20} /></button>
        <button className="settings-row destructive" onClick={() => open("Profile & account")}>Manage or erase local workspace<Icon name="trash" width={20} height={20} /></button>
      </Group>
    </div>
  </div>;

}

export function SettingsDetail({ screen, workspace, update, back, reset, onImport, removeImport }: SettingsProps & {
  screen: SettingsScreenName; back: () => void; reset: () => Promise<void>;
  onImport: (value: NonNullable<import("../setup-data").SetupData["canvas"]>) => void; removeImport: () => Promise<void>;
}) {
  const { user, preview, signOut } = useAuth();
  const [profile, setProfile] = useState(workspace.profile);
  const [importing, setImporting] = useState<"courses" | "reconnect" | null>(null);
  const { canvasSync, refreshCanvas } = useWorkspace();
  const [pending, setPending] = useState(false);
  const [notice, setNotice] = useState("");

  const source = workspace.import;
  const syncing = canvasSync.status === "syncing";
  const reconnect = canvasSync.status === "reconnect";
  const failed = canvasSync.status === "error";
  const count = source?.courseIds?.length;
  const warnings = source?.warnings ?? [];
  const quizOnly = warnings.every(w => /quiz list unavailable|quizzes: canvas does not allow access/i.test(w));
  const syncedAt = source && new Date(source.importedAt);
  const lastSync = syncedAt?.toLocaleString(undefined, { month: "short", day: "numeric", hour: "numeric", minute: "2-digit" });

  async function perform(action: () => Promise<void>) {
    setPending(true);
    setNotice("");
    try { await action(); }
    catch (error) { setNotice(error instanceof Error ? error.message : "Couldn’t finish. Try again."); }
    finally { setPending(false); }
  }

  async function setReminders(enabled: boolean) {
    update({ reminders: enabled });
    setNotice("");
    if (enabled && "Notification" in window && Notification.permission === "default") {
      setPending(true);
      try {
        if (await Notification.requestPermission() !== "granted") setNotice("Pace will show reminders inside the app.");
      } catch {
        setNotice("Pace will show reminders inside the app.");
      } finally {
        setPending(false);
      }
    }
  }

  return <div className="stack">
    <button className="text-button back-button" onClick={back}><Icon name="chevron" width={16} />Settings</button>
    <h1>{screen}</h1>
    {screen === "Profile & account" && <>
      <Group title="Account">
        <div className="settings-row"><span>{preview ? "Local preview" : "Signed in"}<small className="settings-detail muted">{user?.email || "Development only"}</small></span></div>
        <button className="settings-row destructive" disabled={pending} onClick={() => void perform(signOut)}>{preview ? "Exit preview" : "Sign out"}</button>
      </Group>
      <form className="stack" onSubmit={e => { e.preventDefault(); update({ profile: cleanProfile(profile) }); back(); }}>
        <ProfileFields value={profile} change={setProfile} />
        <button className="primary-button">Save profile</button>
      </form>
      <Group title="Workspace">
        <div className="settings-row muted">This workspace is stored in this browser.</div>
        <button className="settings-row destructive" disabled={pending} onClick={() => {
          if (window.confirm("Erase this workspace and its assignments, sessions, and study history?")) void perform(reset);
        }}>Erase local workspace</button>
      </Group>
    </>}
    {screen === "Canvas & Outlook" && <div className="connections">
      <section className="group provider" aria-label="Canvas">
        <header className="provider-header">
          <div className="provider-name">
            <span className="provider-icon"><Icon name="school" /></span>
            <div><h2>Canvas</h2><p className="muted small">{source?.host ?? "Assignments, quizzes and discussions"}</p></div>
          </div>
          {source && <span role="status" className={`badge ${syncing ? "neutral" : reconnect || failed ? "warning-badge" : "green"}`}>
            {syncing ? "Syncing…" : reconnect ? "Sync paused" : failed ? "Sync failed" : "Connected"}
          </span>}
        </header>
        {source && <p className="provider-meta muted">
          {count !== undefined && <span>{count} {count === 1 ? "course" : "courses"} selected</span>}
          <span>Last synced <time dateTime={source.importedAt}>{lastSync}</time></span>
        </p>}
        {reconnect && <p className="provider-message" role="alert">Reconnect to resume automatic updates. Your coursework and study plan are saved.</p>}
        {failed && <p className="provider-message" role="alert">{canvasSync.message}</p>}
        {!preview ? <p className="provider-message muted">School-approved Canvas integration is not available for Pace accounts yet.</p> : <div className="provider-actions">
          {!source || reconnect
            ? <button className="primary-button" disabled={pending} onClick={() => setImporting(source ? "reconnect" : "courses")}>
              {source ? "Reconnect Canvas" : "Connect Canvas"}</button>
            : <>
              <button className={failed ? "secondary-button" : "primary-button"} disabled={pending || syncing} onClick={() => setImporting("courses")}>Manage courses</button>
              <button className={failed ? "primary-button" : "secondary-button"} disabled={pending || syncing} onClick={() => void refreshCanvas()}>
                <Icon name="refresh" width={17} />{syncing ? "Syncing…" : failed ? "Retry sync" : "Sync now"}</button>
            </>}
        </div>}
        {preview && warnings.length > 0 && <details className="provider-details">
          <summary><Icon name="alert" width={17} /><span>{quizOnly ? "Some quizzes may be missing" : "Some coursework may be missing"}</span>
            <Icon name="chevron" width={16} /></summary>
          <div className="provider-notes">
            <p>{quizOnly ? "Canvas limited access to quiz lists. Check Canvas for any quizzes missing from Pace." : "Review the last sync for details."}</p>
            <ul>{warnings.map(warning => <li key={warning}>{warning}</li>)}</ul>
          </div>
        </details>}
        {preview && source && <details className="provider-details">
          <summary><Icon name="settings" width={17} /><span>Connection settings</span><Icon name="chevron" width={16} /></summary>
          <div className="provider-options">
            {!reconnect && <button className="text-button" disabled={pending || syncing} onClick={() => setImporting("reconnect")}>Change access token</button>}
            <button className="text-button destructive" disabled={pending} onClick={() => {
              if (window.confirm("Remove imported Canvas coursework, its scheduled sessions and the saved connection from this browser?")) void perform(removeImport);
            }}>Remove Canvas import</button>
          </div>
        </details>}
      </section>
      <section className="group provider" aria-label="Outlook Calendar">
        <header className="provider-header">
          <div className="provider-name"><span className="provider-icon"><Icon name="calendar" /></span><h2>Outlook Calendar</h2></div>
          <span className="muted small">Unavailable</span>
        </header>
      </section>
      {importing && <Modal title={importing === "reconnect" ? (reconnect ? "Reconnect Canvas" : "Change access token") : source ? "Manage courses" : "Connect Canvas"}
        onClose={() => setImporting(null)}>
        <ImportForm connection={source} reconnect={importing === "reconnect"}
          onFinish={data => { onImport(data); setImporting(null); setNotice(""); }} />
      </Modal>}
    </div>}
    {screen === "Study preferences" && <PlanningEditor value={workspace.preferences} save={preferences => { update({ preferences }); back(); }} />}
    {screen === "Study reminders" && <Group title="Study sessions">
      <label className="settings-row">Remind me before study sessions<input type="checkbox" checked={workspace.reminders}
        disabled={pending} onChange={e => void setReminders(e.target.checked)} /></label>
      <p className="settings-row muted">Pace sends a private reminder up to 10 minutes before a session while the web app is open.</p>
    </Group>}
    {notice && <p role="status" className="muted">{notice}</p>}
  </div>;
}

