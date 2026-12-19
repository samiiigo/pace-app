import { useEffect, useRef, useState, type FormEvent } from "react";
import type { CanvasCourse, SetupData } from "../setup-data";
import { importCanvas, newWorkspace, type Workspace } from "../planner";
import { cleanProfile, PlanningFields, ProfileFields } from "./preferences";
import { Group, Modal } from "./ui";
import { Icon } from "./icons";

type CanvasImport = NonNullable<SetupData["canvas"]>;

export function ImportForm({ host, onFinish }: { host?: string; onFinish: (value: CanvasImport) => void }) {
  const [enabled, setEnabled] = useState<boolean | null>(null);
  const [site, setSite] = useState(host ?? "canvas.txstate.edu");
  const [token, setToken] = useState("");
  const [courses, setCourses] = useState<CanvasCourse[] | null>(null);
  const [selected, setSelected] = useState<number[]>([]);
  const [pending, setPending] = useState(false);
  const [error, setError] = useState("");
  const request = useRef<AbortController | null>(null);

  useEffect(() => {
    const controller = new AbortController();
    fetch("/api/canvas", { signal: controller.signal })
      .then(response => response.json())
      .then(value => setEnabled(value.enabled === true))
      .catch(() => { if (!controller.signal.aborted) setEnabled(false); });
    return () => { controller.abort(); request.current?.abort(); };
  }, []);

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (request.current) return;
    const controller = new AbortController();
    request.current = controller;
    setPending(true);
    setError("");
    try {
      const response = await fetch("/api/canvas", {
        method: "POST",
        signal: controller.signal,
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ site, token, ...(courses ? { courseIds: selected } : {}) }),
      });
      const data = await response.json();
      if (controller.signal.aborted) return;
      if (!response.ok) { setError(data.error ?? "Canvas import failed. Try again."); return; }
      if (courses) {
        setToken("");
        onFinish(data);
      } else {
        setCourses(data.courses);
        setSelected(data.courses.slice(0, 100).map((course: CanvasCourse) => course.id));
      }
    } catch {
      if (!controller.signal.aborted) setError("Pace couldn’t complete the request. Try again.");
    } finally {
      request.current = null;
      if (!controller.signal.aborted) setPending(false);
    }
  }

  if (enabled === null) return <p role="status">Checking import availability…</p>;
  if (!enabled) return <p className="muted">Personal Canvas import is available in the personal testing preview.</p>;
  return <form onSubmit={submit} className="form-fields">
    <fieldset disabled={pending} className="form-fields">
      {courses ? <>
        {courses.length ? <p>Choose up to 100 active courses.</p> : <p>Canvas returned no active student courses.</p>}
        {courses.map(course => <label className="toggle" key={course.id}>
          <input type="checkbox" checked={selected.includes(course.id)} disabled={selected.length >= 100 && !selected.includes(course.id)}
            onChange={e => setSelected(e.target.checked ? [...selected, course.id] : selected.filter(id => id !== course.id))} />
          <span>{course.name}<small className="settings-detail muted">{course.code}</small></span>
        </label>)}
        <button type="button" className="secondary-button" onClick={() => { setCourses(null); setToken(""); setError(""); }}>Change credentials</button>
      </> : <>
        <p className="muted">Pace uses your personal token to read assignments during this import.</p>
        <label>Canvas site<input required value={site} onChange={e => setSite(e.target.value)} maxLength={300} autoCapitalize="none" spellCheck={false} /></label>
        <label>Personal access token<input required value={token} onChange={e => setToken(e.target.value)} maxLength={512} type="password" autoComplete="off" /></label>
      </>}
    </fieldset>
    {error && <p role="alert" className="warning">{error}</p>}
    <button className="primary-button" disabled={pending || (!!courses && !selected.length)}>
      {courses ? (pending ? "Importing assignments…" : "Import assignments") : (pending ? "Loading courses…" : "Load active courses")}
    </button>
  </form>;
}

const titles = ["Welcome to Pace", "Connect Canvas", "Your study routine", "Review your setup"];

export function Setup({ onFinish, finishLabel = "Open Today" }: { onFinish: (workspace: Workspace) => void; finishLabel?: string }) {
  const [draft, setDraft] = useState(newWorkspace);
  const [step, setStep] = useState(0);
  const [importing, setImporting] = useState(false);
  const preferences = draft.preferences;
  return <main className="setup-shell">
    <header className="setup-header">
      <div className="setup-nav">
        {step > 0 ? <button className="text-button back-button" onClick={() => setStep(step - 1)}><Icon name="chevron" width={20} />Back</button> : <span className="setup-brand"><span className="brand-mark"><Icon name="clock" width={20} /></span>Pace</span>}
        <span>Step {step + 1} of {titles.length}</span>
        {step === 1 ? <button type="button" className="text-button" onClick={() => setStep(2)}>Skip</button> : <span aria-hidden="true" />}
      </div>
      <progress className="setup-progress" value={step + 1} max={titles.length} aria-label="Setup progress" />
      <div className="compact-stack"><h1>{titles[step]}</h1>{step === 1 && <p className="muted">Pace reads your assignments and due dates in read-only mode. We never ask for your password or submit coursework.</p>}</div>
    </header>
    <form className="stack setup-body" onSubmit={e => {
      e.preventDefault();
      if (step < 3) setStep(step + 1);
      else onFinish({ ...draft, ready: true, profile: cleanProfile(draft.profile) });
    }}>
      {step === 0 && <>
        <p className="group setup-card">Organize assignments, set aside study time, and track your progress on this device.</p>
        <ProfileFields value={draft.profile} change={profile => setDraft({ ...draft, profile })} />
      </>}
      {step === 1 && <div className="setup-grid">
        <Group title="School & account">
          <div className="setup-account">
            <div className="split">
              <div className="setup-school"><span className="school-icon"><Icon name="school" /></span>
                <div><strong>{draft.profile.institution || "Canvas LMS"}</strong><small className="settings-detail muted">{draft.import?.host ?? "Connect your school account"}</small></div>
              </div>
              <span className="badge green"><Icon name="check" width={14} />Read-only</span>
            </div>
            <ul className="setup-benefits">
              <li><Icon name="check" width={18} />Import assignments and due dates</li>
              <li><Icon name="check" width={18} />Keep Canvas grades and submissions intact</li>
            </ul>
            {draft.import && <p className="small success-text">{draft.assignments.length} assignments imported</p>}
          </div>
        </Group>
        <Group title="Remaining setup">
          <button className="settings-row setup-next-row" type="button" onClick={() => setImporting(true)}>
            <Icon name="today" className="accent" width={20} height={20} /><span>Select active courses<small className="settings-detail muted">Import assignments with a personal API key</small></span><Icon name="chevron" width={16} />
          </button>
          <div className="settings-row setup-next-row"><Icon name="calendar" className="accent" width={20} height={20} /><span>Outlook calendar<small className="settings-detail muted">Optional · Connection awaits configuration</small></span></div>
          <div className="settings-row setup-next-row"><Icon name="clock" className="accent" width={20} height={20} /><span>Study hours & deadline buffer<small className="settings-detail muted">{preferences.cap} min daily cap · {preferences.zone || "Device time zone"}</small></span><small className="muted">Step 3</small></div>
        </Group>
      </div>}
      {step === 2 && <div className="setup-grid"><PlanningFields value={preferences} change={value => setDraft({ ...draft, preferences: value })} /></div>}
      {step === 3 && <div className="setup-grid">
        <Group title="Workspace">
          <div className="settings-row">Profile<span className="muted">{draft.profile.name.trim() || "Local workspace"}</span></div>
          {draft.profile.institution && <div className="settings-row">Institution<span className="muted">{draft.profile.institution}</span></div>}
          <div className="settings-row">Coursework<span className="muted">{draft.import ? `${draft.assignments.length} Canvas assignments` : "Manual entry"}</span></div>
          <div className="settings-row">Calendar<span className="muted">Pace only</span></div>
        </Group>
        <Group title="Study routine">
          <div className="settings-row">Time zone<span className="muted">{preferences.zone || "Device"}</span></div>
          <div className="settings-row">Default session<span className="muted">{preferences.duration} min</span></div>
          <div className="settings-row">Daily limit<span className="muted">{preferences.cap} min</span></div>
          <div className="settings-row">Deadline buffer<span className="muted">{preferences.buffer} min</span></div>
        </Group>
      </div>}
      <footer className="setup-actions">
        {step === 1 && <>
          <button className="secondary-button" type="submit">{draft.import ? "Continue" : "Use manual mode without Canvas"}</button>
          <button className="primary-button" type="button" onClick={() => setImporting(true)}><Icon name="external" width={20} />{draft.import ? "Import again" : "Connect Canvas"}</button>
        </>}
        {step !== 1 && <button className="primary-button">{step === 3 ? <>{finishLabel} <Icon name="arrow" width={18} /></> : "Continue"}</button>}
      </footer>
    </form>
    {importing && <Modal title="Import Canvas assignments" onClose={() => setImporting(false)}>
      <ImportForm host={draft.import?.host} onFinish={canvas => {
        setDraft(value => importCanvas(value, canvas));
        setImporting(false);
      }} />
    </Modal>}
  </main>;
}
