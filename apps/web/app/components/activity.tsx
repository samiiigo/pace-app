import { dateKey, dateTime, formatDate, type Workspace } from "../planner";
import Link from "next/link";
import { Icon } from "./icons";
import { Group } from "./ui";

export function ActivityScreen({ workspace, today, onBack }: { workspace: Workspace; today: string; onBack: () => void }) {
  const { import: source, effort, preferences: { zone } } = workspace;
  const synced = source ? Date.parse(source.importedAt) : null;
  return <div className="stack activity-screen">
    <header className="activity-header">
      <div className="split"><button className="text-button back-button" onClick={onBack}><Icon name="chevron" width={20} />Back</button>
        <Link href="/settings/connections" className="primary-button"><Icon name="refresh" width={20} />Import Canvas</Link></div>
      <div><h1>Activity</h1><p className="page-subtitle">Canvas imports and study time</p></div>
    </header>
    {synced !== null && Number.isFinite(synced) ? <Group title={dateKey(synced, zone) === today ? `Today · ${formatDate(synced, zone, { month: "short", day: "numeric" })}` : formatDate(synced, zone, { month: "short", day: "numeric" })}>
      <div className="activity-entry compact-stack">
        <div className="split"><span className="badge green">Imported</span><span className="muted mono">{formatDate(synced, zone, { timeStyle: "short" })}</span></div>
        <strong>Last successful Canvas import</strong><p className="muted">{source?.host} · Assignments imported in read-only mode.</p>
      </div>
    </Group> : <Group title="Sync history"><div className="activity-entry compact-stack">
      <strong>No sync activity yet</strong><p className="muted">Updates from connected sources will appear here.</p>
    </div></Group>}
    {effort.length > 0 && <Group title="Logged study time">
      {effort.map(entry => <div className="activity-entry compact-stack" key={entry.id}><div className="split"><span className="badge green">Logged</span><span className="muted mono">{formatDate(entry.loggedAt, zone, dateTime)}</span></div><strong>{entry.title}</strong>
        <p className="muted">{entry.actualMinutes} min study time · {entry.course}</p></div>)}
    </Group>}
  </div>;
}
