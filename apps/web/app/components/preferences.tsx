import { useState } from "react";
import { defaultQuietHours, defaultStudyHours, type Preferences, type Profile } from "../planner";
import { Group } from "./ui";

export function ProfileFields({ value, change }: { value: Profile; change: (value: Profile) => void }) {
  return <Group title="Local profile"><div className="form-fields">
    <label>Display name<input value={value.name} onChange={e => change({ ...value, name: e.target.value })} /></label>
    <label>Institution<input value={value.institution} onChange={e => change({ ...value, institution: e.target.value })} /></label>
  </div></Group>;
}

export function PlanningFields({ value, change }: { value: Preferences; change: (value: Preferences) => void }) {
  const device = Intl.DateTimeFormat().resolvedOptions().timeZone;
  const [zones] = useState(() => [...new Set([device, "UTC", ...Intl.supportedValuesOf("timeZone"), value.zone].filter(Boolean))].sort());
  return <>
    <Group title="Time zone"><label className="settings-row">Planning time zone<select value={value.zone} onChange={e => change({ ...value, zone: e.target.value })}>
      <option value="">Device</option>{zones.map(zone => <option key={zone}>{zone}</option>)}
    </select></label></Group>
    <Group title="Study availability">
      {(["study", "quiet"] as const).map(key => {
        const hours = value[key];
        return <div className="form-fields" key={key}>
          <label className="toggle"><input type="checkbox" checked={!!hours} onChange={e => change({ ...value, [key]: e.target.checked ? (key === "study" ? defaultStudyHours : defaultQuietHours) : null })} />Use {key} hours</label>
          {hours && <div className="setup-field-pair">{(["start", "end"] as const).map(field =>
            <label key={field}>{key === "study" ? "Study" : "Quiet"} {field}
              <input type="time" required value={hours[field]} onChange={e => change({ ...value, [key]: { ...hours, [field]: e.target.value } })} />
            </label>)}</div>}
        </div>;
      })}
      <p className="settings-row muted">Hours repeat daily. An end time earlier than the start crosses midnight.</p>
    </Group>
    <Group title="Session preferences"><div className="form-fields">
      {([
        ["duration", "Default session", 5, 180], ["break", "Break between sessions", 0, 60],
        ["cap", "Daily limit", 30, 1440], ["buffer", "Deadline buffer", 0, 10080],
      ] as const).map(([key, label, min, max]) => <label key={key}>{label} (min)
        <input type="number" min={min} max={max} required value={Number.isNaN(value[key]) ? "" : value[key]} onChange={e => change({ ...value, [key]: e.target.valueAsNumber })} />
      </label>)}
    </div></Group>
  </>;
}

export function PlanningEditor({ value, save }: { value: Preferences; save: (value: Preferences) => void }) {
  const [draft, setDraft] = useState(value);
  return <form className="stack" onSubmit={e => { e.preventDefault(); save(draft); }}>
    <PlanningFields value={draft} change={setDraft} />
    <button className="primary-button">Save study preferences</button>
  </form>;
}

export function cleanProfile(profile: Profile) {
  return { name: profile.name.trim(), institution: profile.institution.trim() };
}
