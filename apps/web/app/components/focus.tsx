import { Overview } from "./study-guide";
import type { Assignment } from "../planner";
import { useEffect, useState } from "react";
import { elapsedSeconds, pauseFocus, type Focus } from "../planner";
import { Icon } from "./icons";
import { Modal } from "./ui";

function clock(seconds: number, showHours = false) {
  const minutes = Math.floor(seconds / 60);
  const values = showHours || minutes >= 60 ? [Math.floor(minutes / 60), minutes % 60] : [minutes];
  return [...values, seconds % 60].map(value => String(value).padStart(2, "0")).join(":");
}

function MinutesForm({ label, initial, action, save }: { label: string; initial: string; action: string; save: (minutes: number) => void }) {
  const [value, setValue] = useState(initial);
  const valid = Number.isSafeInteger(Number(value)) && Number(value) > 0;
  return <form className="form-fields" onSubmit={e => { e.preventDefault(); if (valid) save(Number(value)); }}>
    <label>{label}<input type="number" min={1} required value={value} onChange={e => setValue(e.target.value)} /></label>
    <button className="primary-button" disabled={!valid}>{action}</button>
  </form>;
}

export function FocusScreen({ item, focus, change, save, close }: {
  item?: Assignment; focus: Focus; change: (value: Focus) => void; save: (minutes: number, seconds: number | null) => void; close: () => void;
}) {
  const [now, setNow] = useState(Date.now);
  const [manual, setManual] = useState(false);
  useEffect(() => {
    const timer = setInterval(() => setNow(Date.now()), 250);
    return () => clearInterval(timer);
  }, []);
  const elapsed = elapsedSeconds(focus, now);
  const running = focus.runningSince !== null;
  const planned = focus.target.minutes ? focus.target.minutes * 60 : null;
  const confirmation = focus.confirmation;
  const suggested = confirmation ? String(Math.max(1, Math.round(confirmation.seconds / 60))) : "";
  return <div className="stack focus-screen">
    <header className="split focus-heading">
      <button className="text-button" onClick={close}><Icon name="close" width={16} />Close</button>
      <h1>Focus</h1>
      <button className="text-button" onClick={() => setManual(true)}>Log time</button>
    </header>
    <div className="focus-main">
      <div className="focus-context">
        <span className="course-icon blue"><Icon name="book" /></span>
        <strong className="accent">{focus.target.course} · {focus.target.assignment}</strong>
        <h2>{focus.target.title}</h2>
        {item && <Overview item={item} />}
      </div>
      <section className="group timer-card">
        <span className={running ? "badge focus-state" : "badge neutral"}>{running ? "● Focusing" : "Paused"}</span>
        <output className="focus-clock" aria-label="Elapsed time" aria-live="off">{clock(elapsed, true)}</output>
        {planned !== null && <>
          <p className="muted">{focus.target.minutes} min planned · {clock(Math.max(0, planned - elapsed))} remaining</p>
          <progress max={planned} value={Math.min(planned, elapsed)} aria-label="Planned time used" />
        </>}
      </section>
    </div>
    {confirmation ? <>
      <section className="group card-body compact-stack">
        <h2 className="group-heading">Confirm actual effort</h2>
        <p className="muted">Measured {clock(confirmation.seconds)}{planned === null ? "." : ` against ${focus.target.minutes} min planned.`}</p>
        <MinutesForm label="Actual minutes" initial={suggested} action="Confirm effort" save={minutes => save(minutes, confirmation.seconds)} />
      </section>
      <button className="secondary-button" onClick={() => change({ ...focus, confirmation: undefined, runningSince: confirmation.resume ? Date.now() : null })}>Cancel confirmation</button>
    </> : <div className="button-row">
      <button className="primary-button" onClick={() => change(running ? pauseFocus(focus, Date.now()) : { ...focus, runningSince: Date.now() })}>
        <Icon name={running ? "pause" : "play"} />{running ? "Pause" : "Resume"}
      </button>
      <button className="secondary-button destructive" onClick={() => {
        const time = Date.now();
        change({ ...pauseFocus(focus, time), confirmation: { seconds: elapsedSeconds(focus, time), resume: running } });
      }}>End session</button>
    </div>}
    <p className="small muted focus-note">Logged effort stays in Pace.</p>
    {manual && <Modal title="Log time" onClose={() => setManual(false)}>
      <p className="muted">Enter the total time spent on this session.</p>
      <MinutesForm label="Minutes" initial={suggested} action="Save" save={minutes => save(minutes, null)} />
    </Modal>}
  </div>;
}
