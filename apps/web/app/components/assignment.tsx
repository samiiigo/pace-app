import { studySource, type StudyGuide } from "../study";
import { StudyCard } from "./study-guide";
import { useMemo, useState } from "react";
import { canvasKindLabel, canvasStatusLabel } from "../setup-data";
import { dateTime, endsAt, formatDate, parseWall, sessionChecks, sessionTime, wallTime,
  type Assignment, type Session, type Step, type Target, type Workspace } from "../planner";
import { authEndpoint } from "../auth-client";
import { Icon } from "./icons";
import { Group, Modal } from "./ui";

export function AssignmentEditor({ original, zone, save, close }: {
  original?: Assignment; zone: string; save: (item: Assignment) => void; close: () => void;
}) {
  const [title, setTitle] = useState(original?.title ?? "");
  const [course, setCourse] = useState(original?.course ?? "");
  const [instructions, setInstructions] = useState(original?.instructions ?? "");
  const [hasDue, setHasDue] = useState(original?.due != null);
  const [due, setDue] = useState(() => wallTime(original?.due ?? Date.now(), zone));
  const deadline = hasDue ? parseWall(due, zone, original?.due) : null;
  return <Modal title={original ? "Edit assignment" : "Add assignment"} onClose={close}>
    <form className="form-fields" onSubmit={e => {
      e.preventDefault();
      save({
        notes: original?.notes,
        guide: title.trim() === original?.title && instructions.trim() === original.instructions ? original.guide : undefined,
        id: original?.id ?? crypto.randomUUID(), steps: original?.steps ?? [], estimate: original?.estimate ?? null,
        done: original?.done ?? false, title: title.trim(), course: course.trim(), instructions: instructions.trim(), due: deadline,
      });
    }}>
      <label>Title<input required value={title} onChange={e => setTitle(e.target.value)} /></label>
      <label>Course<input required value={course} onChange={e => setCourse(e.target.value)} /></label>
      <label>Instructions<textarea rows={3} value={instructions} onChange={e => setInstructions(e.target.value)} /></label>
      <label className="toggle"><input type="checkbox" checked={hasDue} onChange={e => setHasDue(e.target.checked)} />Set due date</label>
      {hasDue && <label>Due<input type="datetime-local" required value={due} onChange={e => setDue(e.target.value)} /></label>}
      {hasDue && due && deadline === null && <p role="alert" className="warning">Choose a valid time in your planning time zone.</p>}
      <button className="primary-button" disabled={!title.trim() || !course.trim() || (hasDue && deadline === null)}>Save</button>
    </form>
  </Modal>;
}

export function ScheduleEditor({ original, workspace, assignment, save, remove, close }: {
  original?: Session; workspace: Workspace; assignment: Assignment;
  save: (session: Session) => void; remove: (id: string) => void; close: () => void;
}) {
  const { zone, duration } = workspace.preferences;
  const [start, setStart] = useState(() => wallTime(original?.start ?? Date.now() + 300_000, zone));
  const [minutes, setMinutes] = useState(original?.minutes ?? Math.min(480, assignment.estimate ?? duration));
  const [pinned, setPinned] = useState(original?.pinned ?? false);
  const [id] = useState(() => original?.id ?? crypto.randomUUID());
  const parsed = parseWall(start, zone, original?.start);
  const valid = parsed !== null && Number.isInteger(minutes) && minutes >= 1 && minutes <= 480;
  const draft = useMemo(() => valid ? {
    id, assignmentId: assignment.id, start: parsed, minutes, pinned, done: original?.done ?? false,
  } : null, [valid, id, assignment.id, parsed, minutes, pinned, original?.done]);
  const checks = useMemo(() => draft && sessionChecks(draft, workspace, assignment), [draft, workspace, assignment]);
  return <Modal title={original ? "Edit session" : "Schedule session"} onClose={close}>
    <form className="form-fields" onSubmit={e => { e.preventDefault(); if (draft && !checks?.conflict) save(draft); }}>
      <strong>{assignment.title}</strong>
      <label>Starts<input required type="datetime-local" value={start} onChange={e => setStart(e.target.value)} /></label>
      {start && parsed === null && <p role="alert" className="warning">Choose a valid time in your planning time zone.</p>}
      <label>Duration (min)<input required type="number" min={1} max={480} value={Number.isNaN(minutes) ? "" : minutes} onChange={e => setMinutes(e.target.valueAsNumber)} /></label>
      <label className="toggle"><input type="checkbox" checked={pinned} onChange={e => setPinned(e.target.checked)} />Pin time</label>
      {draft && <p className="muted">Ends {formatDate(endsAt(draft), zone, dateTime)} · Saved in Pace</p>}
      {checks?.warnings.map(message => <p className="warning" key={message}><Icon name="alert" width={16} /> {message}</p>)}
      {checks?.conflict && <p role="alert" className="warning">Choose a time outside other sessions.</p>}
      <button className="primary-button" disabled={!draft || checks?.conflict}>Save</button>
      {original && <button className="destructive secondary-button" type="button" onClick={() => {
        if (window.confirm("Remove this session?")) remove(original.id);
      }}>Remove session</button>}
    </form>
  </Modal>;
}

function EstimateEditor({ estimate, close, save }: { estimate: number | null; close: () => void; save: (value: number | null) => void }) {
  const [minutes, setMinutes] = useState(estimate ?? NaN);
  return <Modal title="Edit estimate" onClose={close}>
    <form className="form-fields" onSubmit={e => { e.preventDefault(); save(minutes); }}>
      <label>Estimated minutes<input type="number" min={1} required value={Number.isNaN(minutes) ? "" : minutes} onChange={e => setMinutes(e.target.valueAsNumber)} /></label>
      <input type="range" min={1} max={240} value={Math.min(240, minutes || 1)} onChange={e => setMinutes(e.target.valueAsNumber)} aria-label="Adjust estimated minutes" />
      <button className="primary-button" disabled={!Number.isInteger(minutes) || minutes < 1}>Save</button>
      {estimate !== null && <button className="secondary-button" type="button" onClick={() => save(null)}>Restore original estimate</button>}
    </form>
  </Modal>;
}

function StepEditor({ steps, close, save }: { steps: Step[]; close: () => void; save: (value: Step[]) => void }) {
  const [draft, setDraft] = useState(steps);
  return <Modal title="Edit steps" onClose={close}>
    <form className="form-fields" onSubmit={e => { e.preventDefault(); save(draft.map(step => ({ ...step, title: step.title.trim() }))); }}>
      {draft.map((step, index) => <div className="step-edit" key={step.id}>
        <label>Step {index + 1}<input required value={step.title} onChange={e => setDraft(draft.map(item => item.id === step.id ? { ...item, title: e.target.value } : item))} /></label>
        <button type="button" className="round-button" aria-label={`Remove step ${index + 1}`} onClick={() => setDraft(draft.filter(item => item.id !== step.id))}><Icon name="close" /></button>
      </div>)}
      <button type="button" className="secondary-button" onClick={() => setDraft([...draft, { id: crypto.randomUUID(), title: "", done: false }])}><Icon name="plus" />Add step</button>
      <button className="primary-button" disabled={draft.some(step => !step.title.trim())}>Save</button>
    </form>
  </Modal>;
}

export function focusTarget(item: Assignment, session?: Session, step?: Step): Target {
  return {
    assignmentId: item.id, assignment: item.title, course: item.course,
    title: step?.title ?? item.title, minutes: step ? step.minutes ?? null : session?.minutes ?? item.estimate,
    sessionId: session?.id, stepId: step?.id,
  };
}

type SuggestedStep = { title: string; minutes: number; evidence: string };

function PlanPreview({ item, close, update }: {
  item: Assignment; close: () => void; update: (item: Assignment) => void;
}) {
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState("");
  const [steps, setSteps] = useState<SuggestedStep[]>([]);
  const [guide, setGuide] = useState<StudyGuide>();
  const [source] = useState({ title: item.title, instructions: studySource(item) });
  const changed = item.title !== source.title || studySource(item) !== source.instructions;
  const total = steps.reduce((sum, step) => sum + step.minutes, 0);

  async function generate() {
    setLoading(true);
    setError("");
    try {
      const endpoint = authEndpoint();
      if (!endpoint) throw new Error("Pace’s API is not configured.");
      const response = await fetch(endpoint + "assignment-plan", {
        method: "POST", credentials: "include", redirect: "error", cache: "no-store",
        headers: { "Content-Type": "application/json" }, body: JSON.stringify(source),
        signal: AbortSignal.timeout(45000),
      });
      const data = await response.json().catch(() => null);
      if (!response.ok || !data?.steps?.length || !data.guide) {
        setError(typeof data?.detail === "string" ? data.detail : "Couldn’t generate a plan. Try again.");
        return;
      }
      setGuide(data.guide);
      setSteps(data.steps);
    } catch {
      setError("Couldn’t reach Pace. Check your connection and try again.");
    } finally { setLoading(false); }
  }

  return <Modal title="Plan with AI" onClose={close}>
    <div className="compact-stack">
      {changed ? <p role="alert">The assignment changed. Close and reopen to use the latest instructions.</p>
        : steps.length && guide ? <>
          <strong>Complexity {guide.complexity}/10</strong>
          <p>{guide.summary}</p>
          <p className="small muted">{guide.rationale}</p>
          <details className="guide-notes"><summary>Study notes and example</summary>
            {guide.concepts.map((text, i) => <p key={i}>{text}</p>)}<p>{guide.example}</p>
            {guide.missing.map((text, i) => <p key={i}>{text}</p>)}
          </details>
          <strong>{total} min · Suggested steps</strong>
          {steps.map((step, index) => <div key={index}>
            <div className="split"><span className="instructions">{index + 1}. {step.title}</span><strong className="step-minutes">{step.minutes} min</strong></div>
            <p className="muted small instructions">“{step.evidence}”</p>
          </div>)}
          <button className="secondary-button" onClick={() => {
            update({ ...item, guide });
            close();
          }}>Save study guide only</button>
          <p className="muted small">Check the suggestions against your instructions. Applying sets the estimate to {total} min{item.steps.length ? " and replaces all steps, including completed ones" : ""}.</p>
          <button className="primary-button" onClick={() => {
            update({ ...item, guide, estimate: total, steps: steps.map(step => ({ id: crypto.randomUUID(), title: step.title, minutes: step.minutes, done: false })) });
            close();
          }}>{item.steps.length ? "Replace steps and estimate" : "Apply plan"}</button>
        </> : <>
          <p>Generate study notes, a checklist and time estimate for <strong>{source.title}</strong>.</p>
          <p className="small muted">Pace sends the assignment title, instructions and saved study material to OpenRouter and its model provider. Review the suggestions before saving.</p>
          {!source.instructions.trim() && <p className="warning">Only the title is available. Expect a general plan.</p>}
          {error && <p role="alert" className="warning">{error}</p>}
          <button className="primary-button" disabled={loading} onClick={generate}>
            {loading ? "Generating plan…" : error ? "Try again" : "Generate plan"}
          </button>
        </>}
      <button className="secondary-button" onClick={close}>Cancel</button>
    </div>
  </Modal>;
}

export function AssignmentDetail({ item, workspace, selectedSession, back, update, plan, focus, saveSession, removeSession }: {
  item: Assignment; workspace: Workspace; selectedSession?: string; back: () => void;
  update: (item: Assignment) => void; plan: (date: number) => void; focus: (target: Target) => void;
  saveSession: (session: Session) => void; removeSession: (id: string) => void;
}) {
  const [editor, setEditor] = useState<"ai" | "assignment" | "estimate" | "steps" | "session" | "instructions" | null>(null);
  const [sessionDraft, setSessionDraft] = useState<Session>();
  const close = () => setEditor(null);
  const { zone } = workspace.preferences;
  const sessions = workspace.sessions.filter(session => session.assignmentId === item.id).sort((a, b) => a.start - b.start);
  const remaining = sessions.filter(session => !session.done);
  const session = remaining.find(value => value.id === selectedSession) ?? remaining[0];
  const next = item.steps.find(step => !step.done);
  const coverage = item.estimate && Math.min(100, Math.round(sessions.reduce((sum, value) => sum + value.minutes, 0) / item.estimate * 100));
  const review = () => plan(session?.start ?? sessions[0]?.start ?? item.due ?? Date.now());
  return <div className="stack assignment-screen">
    <header className="detail-nav">
      <button className="text-button back-button" onClick={back}><Icon name="chevron" width={16} />Back</button>
      <details className="options"><summary aria-label="Assignment options">•••</summary><div className="group">
        {!item.canvas && <button className="settings-row" onClick={() => setEditor("assignment")}>Edit assignment</button>}
        {item.instructions && <button className="settings-row" onClick={() => setEditor("instructions")}>Assignment instructions</button>}
        <button className="settings-row" onClick={() => { update({ ...item, done: !item.done }); back(); }}>{item.done ? "Reopen assignment" : "Mark complete in Pace"}</button>
        <button className="settings-row" onClick={review}>Review plan</button>
      </div></details>
    </header>
    <div className="assignment-header">
      <div className="detail-title">
        <strong className="accent">{item.course}</strong><h1>{item.title}</h1>
        <div className="assignment-meta">
          <p className="muted">{item.due !== null ? `Due ${formatDate(item.due, zone, dateTime)}` : "No due date"}</p>
          {item.canvas && <>
            <span className="muted small">{canvasKindLabel(item.canvas.kind)} · Canvas: {canvasStatusLabel(item.canvas.submissionStatus, item.canvas.submitted)}</span>
            {item.canvas.url.startsWith("https://") && <a className="action-link" href={item.canvas.url} target="_blank" rel="noopener noreferrer"><Icon name="external" width={16} height={16} />Open in Canvas</a>}
          </>}
        </div>
      </div>
      <div className="button-row assignment-actions">
        <button className="secondary-button" onClick={review}>Review plan</button>
        {(workspace.activeFocus || !item.done) && <button className="primary-button" onClick={() => focus(focusTarget(item, next ? undefined : session, next))}>
          <Icon name={workspace.activeFocus ? "clock" : "play"} />{workspace.activeFocus ? "Return to Focus" : next ? "Start next step" : "Start focus"}
        </button>}
      </div>
    </div>
    <div className="assignment-grid">
      <div className="stack">
        <StudyCard item={item} update={update} generate={() => setEditor("ai")}
          deadline={item.due === null ? "" : "Due " + formatDate(item.due, zone, dateTime)} />
        <Group title="Assignment instructions">
          <div className="card-body compact-stack">
            {item.instructions ? <p className="instructions">{item.instructions}</p>
              : <p className="muted">{item.canvas ? "No instructions were provided by Canvas. Open in Canvas to check for additional content or attachments." : "No instructions added yet."}</p>}
          </div>
        </Group>
        <section>
        <div className="section-heading"><h2 className="group-heading">Action plan</h2><button className="text-button" onClick={() => setEditor("steps")}>Edit steps</button></div>
        <div className="group">{item.steps.length ? item.steps.map(step =>
          <label className="settings-row step-row" key={step.id}><input type="checkbox" checked={step.done}
            onChange={() => update({ ...item, steps: item.steps.map(value => value.id === step.id ? { ...value, done: !value.done } : value) })} />
            <span className={step.done ? "checked-step muted" : ""}>{step.title}</span>
            {step.minutes && <small className="muted step-minutes">{step.minutes} min</small>}</label>
        ) : <p className="settings-row muted">No steps available</p>}
        </div>
        </section>
      </div>
      <div className="stack">
        <Group title="Estimated effort"><div className="card-body compact-stack">
          <div className="split"><strong className="effort-value">{item.estimate ? `${item.estimate} min` : "No estimate yet"}</strong>{coverage !== null && <span className="success-text small">{coverage}% scheduled</span>}</div>
          {item.estimate && <p className="small muted">Edited in Pace</p>}
          <button className="text-button" onClick={() => setEditor("estimate")}>Edit estimate</button>
        </div></Group>
        <Group title="Scheduled sessions">
          {sessions.length ? sessions.map(value => <div className="settings-row" key={value.id}>
            <div>{formatDate(value.start, zone, { weekday: "short", month: "short", day: "numeric" })}
              <small className="settings-detail muted">{sessionTime(value, zone)} · {value.minutes} min{value.pinned && " · Pinned"}{value.done && " · Complete"}</small></div>
            {!item.done && <button className="text-button" onClick={() => { setSessionDraft(value); setEditor("session"); }}>Edit</button>}
          </div>) : <p className="settings-row muted">No sessions scheduled</p>}
          {!item.done && <div className="card-body"><button className="secondary-button" onClick={() => { setSessionDraft(undefined); setEditor("session"); }}><Icon name="calendar" width={18} height={18} />Schedule session</button></div>}
        </Group>
      </div>
    </div>
    {editor === "ai" && <PlanPreview item={item} close={close} update={update} />}
    {editor === "assignment" && <AssignmentEditor original={item} zone={zone} close={close} save={value => { update(value); close(); }} />}
    {editor === "estimate" && <EstimateEditor estimate={item.estimate} close={close} save={estimate => { update({ ...item, estimate }); close(); }} />}
    {editor === "steps" && <StepEditor steps={item.steps} close={close} save={steps => { update({ ...item, steps }); close(); }} />}
    {editor === "instructions" && <Modal title="Assignment instructions" onClose={close}><p className="instructions">{item.instructions}</p></Modal>}
    {editor === "session" && <ScheduleEditor original={sessionDraft} workspace={workspace} assignment={item} close={close}
      save={value => { saveSession(value); close(); }} remove={id => { removeSession(id); close(); }} />}
  </div>;
}
