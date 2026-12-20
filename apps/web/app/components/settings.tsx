import { useState } from "react";
import type { Workspace } from "../planner";
import { Icon } from "./icons";
import { cleanProfile, PlanningEditor, ProfileFields } from "./preferences";
import { ImportForm } from "./setup";
import { Group } from "./ui";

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
        <SettingLink title={profile.name || "Profile & account"} detail={profile.institution || "Local workspace"} open={() => open("Profile & account")} />
        <label className="settings-row">Appearance
          <select className="appearance-select" value={workspace.appearance} onChange={e => update({ appearance: e.target.value as Workspace["appearance"] })}>
            <option value="system">System</option><option value="light">Light</option><option value="dark">Dark</option>
          </select>
        </label>
      </Group>
      <Group title="Connections">
        <SettingLink title="Canvas LMS" detail={workspace.import ? "Imported · Read-only" : "Manual entry · Import available"} connected={!!workspace.import} open={() => open("Canvas & Outlook")} />
        <SettingLink title="Outlook Calendar" detail="Awaiting configuration" open={() => open("Canvas & Outlook")} />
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
  screen: SettingsScreenName; back: () => void; reset: () => void;
  onImport: (value: NonNullable<import("../setup-data").SetupData["canvas"]>) => void; removeImport: () => void;
}) {
  const [profile, setProfile] = useState(workspace.profile);
  const [importing, setImporting] = useState(false);
  const [pending, setPending] = useState(false);
  const [notice, setNotice] = useState("");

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
      <form className="stack" onSubmit={e => { e.preventDefault(); update({ profile: cleanProfile(profile) }); back(); }}>
        <ProfileFields value={profile} change={setProfile} />
        <button className="primary-button">Save profile</button>
      </form>
      <Group title="Workspace">
        <div className="settings-row muted">This workspace is stored in this browser.</div>
        <button className="settings-row destructive" onClick={() => {
          if (window.confirm("Erase this workspace and its assignments, sessions, and study history?")) reset();
        }}>Erase local workspace</button>
      </Group>
    </>}
    {screen === "Canvas & Outlook" && <Group title="Sources">
      <div className="settings-row"><span>Canvas LMS<small className="muted settings-detail">{workspace.import?.host ?? "Manual entry"}</small></span></div>
      <button className="settings-row accent" aria-expanded={importing} onClick={() => setImporting(!importing)}>{workspace.import ? "Refresh Canvas coursework" : "Import Canvas coursework"}<Icon name="download" width={18} /></button>
      {importing && <ImportForm connection={workspace.import} onFinish={data => { onImport(data); setImporting(false); setNotice(`Canvas refresh complete: ${data.assignments.length} items read.`); }} />}
      {workspace.import && <p className="settings-row muted">Last successful import: {new Date(workspace.import.importedAt).toLocaleString()}</p>}
      {workspace.import?.warnings?.map(warning => <p className="settings-row warning" key={warning}>{warning}</p>)}
      {workspace.import && <button className="settings-row destructive" onClick={() => {
        if (window.confirm("Remove Canvas coursework and its scheduled sessions from this workspace?")) { removeImport(); setNotice(""); }
      }}>Remove Canvas import</button>}
      <div className="settings-row"><span>Outlook Calendar<small className="muted settings-detail">Calendar connection awaits configuration.</small></span></div>
    </Group>}
    {screen === "Study preferences" && <PlanningEditor value={workspace.preferences} save={preferences => { update({ preferences }); back(); }} />}
    {screen === "Study reminders" && <Group title="Study sessions">
      <label className="settings-row">Remind me before study sessions<input type="checkbox" checked={workspace.reminders}
        disabled={pending} onChange={e => void setReminders(e.target.checked)} /></label>
      <p className="settings-row muted">Pace sends a private reminder up to 10 minutes before a session while the web app is open.</p>
    </Group>}
    {notice && <p role="status" className="muted">{notice}</p>}
  </div>;
}

