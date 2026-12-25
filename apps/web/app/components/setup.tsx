import { useEffect, useRef, useState, type FormEvent } from "react";
import type { CanvasConnection, CanvasDiscovery, CanvasSnapshot } from "../setup-data";
import { importCanvas, newWorkspace, type Workspace } from "../planner";
import { cleanProfile, PlanningFields, ProfileFields } from "./preferences";
import { Group, Modal } from "./ui";
import { Icon } from "./icons";
import { useAuth } from "./auth";

import { canvasAvailability, CanvasRequestError, discoverCanvas, syncCanvas } from "../canvas-client";

export function ImportForm({ connection, onFinish, reconnect = false }: {
  connection?: CanvasConnection | null; onFinish: (value: CanvasSnapshot) => void; reconnect?: boolean;
}) {
  const [enabled, setEnabled] = useState<boolean | null>(null);
  const [site, setSite] = useState(connection?.host ?? "canvas.txstate.edu");
  const [token, setToken] = useState("");
  const [discovery, setDiscovery] = useState<CanvasDiscovery | null>(null);
  const [selected, setSelected] = useState<string[]>([]);
  const [pending, setPending] = useState(false);
  const [error, setError] = useState("");
  const request = useRef<AbortController | null>(null);
  const original = useRef(connection);

  function acceptDiscovery(data: CanvasDiscovery) {
    const previous = original.current;
    if (previous && (data.host !== previous.host || (previous.accountId && data.accountId !== previous.accountId))) {
      throw new Error("Use the original Canvas account or remove its import before switching accounts.");
    }
    setDiscovery(data);
    setSelected(data.courses.filter(course => !previous?.courseIds || previous.courseIds.includes(course.id))
      .slice(0, 100).map(course => course.id));
  }

  useEffect(() => {
    const controller = new AbortController();
    const previous = original.current;
    setEnabled(null);
    setError("");
    async function load() {
      try {
        const availability = await canvasAvailability(controller.signal);
        if (controller.signal.aborted) return;
        setEnabled(availability.enabled);
        if (availability.enabled && previous?.accountId && !reconnect) {
          request.current = controller;
          setPending(true);
          const data = await discoverCanvas({ site: previous.host, expectedAccountId: previous.accountId }, controller.signal);
          if (!controller.signal.aborted) acceptDiscovery(data);
        }
      } catch (error) {
        if (!controller.signal.aborted) {
          setEnabled(value => value ?? false);
          setError(error instanceof Error ? error.message : "Couldn’t connect to Canvas.");
        }
      } finally {
        if (request.current === controller) request.current = null;
        if (!controller.signal.aborted) setPending(false);
      }
    }
    void load();
    return () => { controller.abort(); request.current?.abort(); request.current = null; };
  }, [reconnect]);

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (request.current || !enabled) return;
    const controller = new AbortController();
    request.current = controller;
    setPending(true);
    setError("");
    try {
      const body = {
        site, ...(token.trim() ? { token: token.trim() } : {}),
        expectedAccountId: discovery?.accountId ?? original.current?.accountId,
      };
      if (!discovery && reconnect && connection?.accountId && connection.courseIds?.length) {
        const data = await syncCanvas({ ...body, courseIds: connection.courseIds, remember: true, refreshExisting: true }, controller.signal);
        if (controller.signal.aborted) return;
        setToken("");
        onFinish(data);
      } else if (discovery) {
        const data = await syncCanvas({ ...body, courseIds: selected, remember: !!token.trim() }, controller.signal);
        if (controller.signal.aborted) return;
        if (data.accountId !== discovery.accountId || data.host !== discovery.host) {
          throw new Error("Canvas account changed. Reload active courses.");
        }
        setToken("");
        onFinish(data);
      } else {
        const data = await discoverCanvas(body, controller.signal);
        if (!controller.signal.aborted) acceptDiscovery(data);
      }
    } catch (error) {
      if (controller.signal.aborted) return;
      setError(error instanceof Error ? error.message : "Pace couldn’t complete the request. Try again.");
      if (error instanceof CanvasRequestError && (error.status === 401 || error.code === "CANVAS_ACCOUNT_MISMATCH")) {
        setToken(""); setDiscovery(null); setSelected([]);
      } else if (error instanceof CanvasRequestError && error.code === "CANVAS_COURSES_CHANGED") {
        setDiscovery(null); setSelected([]);
        if (!token.trim() && original.current?.accountId) {
          try {
            const data = await discoverCanvas({ site, expectedAccountId: original.current.accountId }, controller.signal);
            if (!controller.signal.aborted) acceptDiscovery(data);
          } catch { /* The token form remains available for reconnection. */ }
        }
      }
    } finally {
      if (request.current === controller) request.current = null;
      if (!controller.signal.aborted) setPending(false);
    }
  }

  if (enabled === null) return <p role="status">Checking Canvas connection…</p>;
  if (!enabled) return <p className="muted">{error || "Start Pace’s API with personal Canvas import enabled. This feature is for your own private testing."}</p>;
  if (pending && !discovery && !token) return <p role="status">Loading your active Canvas courses…</p>;
  return <form onSubmit={submit} className="form-fields">
    <fieldset disabled={pending} className="form-fields">
      {discovery ? <>
        <p>Signed in to Canvas as <strong>{discovery.accountName}</strong>.</p>
        {discovery.courses.length ? <p>Choose the active courses to sync. Unchecking a course hides it without deleting your study progress.</p> : <p>Canvas returned no active student courses.</p>}
        {discovery.courses.map(course => <label className="toggle" key={course.id}>
          <input type="checkbox" checked={selected.includes(course.id)} disabled={selected.length >= 100 && !selected.includes(course.id)}
            onChange={e => setSelected(e.target.checked ? [...selected, course.id] : selected.filter(id => id !== course.id))} />
          <span>{course.name}<small className="settings-detail muted">{course.code}</small></span>
        </label>)}
        {token && <button type="button" className="text-button" onClick={() => { setDiscovery(null); setSelected([]); setToken(""); setError(""); }}>Use another token</button>}
      </> : <>
        {connection && <p>Use your Canvas token for <strong>{connection.host}</strong>.</p>}
        <p className="muted small">Pace remembers this connection for up to 90 days in this browser. Only use a trusted device.</p>
        {connection && !connection.accountId && <p className="warning">This older import has no saved account identity. Use the same Canvas account to preserve your existing work.</p>}
        {!connection && <label>Canvas site<input required value={site} onChange={e => setSite(e.target.value)} maxLength={300} autoCapitalize="none" spellCheck={false} /></label>}
        <label>Personal access token<input required value={token} onChange={e => setToken(e.target.value)} maxLength={512} type="password" autoComplete="off" /></label>
      </>}
    </fieldset>
    {error && <p role="alert" className="warning">{error}</p>}
    <button className="primary-button" disabled={pending || (!!discovery && !selected.length)}>
      {discovery ? (pending ? "Reading coursework…" : connection ? "Save courses & sync" : "Import coursework") : reconnect && connection?.accountId && connection.courseIds?.length
        ? (pending ? "Syncing…" : "Save token & sync") : (pending ? "Loading courses…" : "Load active courses")}
    </button>
  </form>;
}

const titles = ["Welcome to Pace", "Connect Canvas", "Your study routine", "Review your setup"];

export function Setup({ onFinish, finishLabel = "Open Today" }: { onFinish: (workspace: Workspace) => void; finishLabel?: string }) {
  const { user, preview, signOut } = useAuth();
  const [accountError, setAccountError] = useState("");
  const [draft, setDraft] = useState(newWorkspace);
  const [step, setStep] = useState(0);
  const [importing, setImporting] = useState(false);
  const preferences = draft.preferences;
  return <main className="setup-shell">
    <header className="setup-header">
      <div className="setup-nav">
        {step > 0 ? <button className="text-button back-button" onClick={() => setStep(step - 1)}><Icon name="chevron" width={20} />Back</button> : <span className="setup-brand"><span className="brand-mark"><Icon name="clock" width={20} /></span>Pace</span>}
        <span>Step {step + 1} of {titles.length}</span>
        {step === 1 ? <button type="button" className="text-button" onClick={() => setStep(2)}>Skip</button> : step === 0 ? <button type="button" className="text-button" onClick={() => void signOut().catch(error => setAccountError(error.message))}>{preview ? "Exit preview" : "Sign out"}</button> : <span aria-hidden="true" />}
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
        {user && <p className="muted small">Signed in as {user.email}</p>}
        {accountError && <p role="alert" className="warning">{accountError}</p>}
        <p className="group setup-card">Organize assignments, set aside study time, and track your progress on this device.</p>
        <ProfileFields value={draft.profile} change={profile => setDraft({ ...draft, profile })} />
      </>}
      {step === 1 && !preview && <p className="group setup-card muted">School-approved Canvas account linking is not available yet. You can add assignments manually and connect Canvas when integration is ready.</p>}
      {step === 1 && preview && <div className="setup-grid">
        <Group title="School & account">
          <div className="setup-account">
            <div className="split">
              <div className="setup-school"><span className="school-icon"><Icon name="school" /></span>
                <div><strong>{draft.profile.institution || "Canvas LMS"}</strong><small className="settings-detail muted">{draft.import?.host ?? "Connect your school account"}</small></div>
              </div>
              <span className="badge green"><Icon name="check" width={14} />Read-only</span>
            </div>
            <ul className="setup-benefits">
              <li><Icon name="check" width={18} />Import assignments, quizzes, discussions and deadlines</li>
              <li><Icon name="check" width={18} />Keep Canvas grades and submissions intact</li>
            </ul>
            {draft.import && <><p className="small success-text">{draft.assignments.length} coursework items imported</p>{draft.import.warnings?.map(warning => <p className="warning small" key={warning}>{warning}</p>)}</>}
          </div>
        </Group>
        <Group title="Remaining setup">
          <button className="settings-row setup-next-row" type="button" onClick={() => setImporting(true)}>
            <Icon name="today" className="accent" width={20} height={20} /><span>Select active courses<small className="settings-detail muted">Import coursework with a personal access token</small></span><Icon name="chevron" width={16} />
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
          <div className="settings-row">Coursework<span className="muted">{draft.import ? `${draft.assignments.length} Canvas items` : "Manual entry"}</span></div>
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
    {importing && <Modal title="Import Canvas coursework" onClose={() => setImporting(false)}>
      <ImportForm connection={draft.import} onFinish={canvas => {
        setDraft(value => importCanvas(value, canvas));
        setImporting(false);
      }} />
    </Modal>}
  </main>;
}
