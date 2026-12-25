import { useState } from "react";
import type { Assignment } from "../planner";
import { studyGuide } from "../study";
import { Modal } from "./ui";

export function Overview({ item, full = false }: { item: Assignment; full?: boolean }) {
  const guide = studyGuide(item);
  return <span className={full ? "study-overview expanded" : "study-overview"}>
    <span className="study-meter" title={guide.rationale}>
      <span className="meter-bars" role="meter" aria-label="Complexity" aria-valuemin={1}
        aria-valuemax={10} aria-valuenow={guide.complexity}>
        {Array.from({ length: 10 }, (_, i) => <span key={i} className={i < guide.complexity ? "filled" : ""} />)}
      </span>
      <span>Complexity <b>{guide.complexity}/10</b></span>
    </span>
    <span className="study-summary">{guide.summary}</span>
    {full && <small className="muted">{item.guide ? "AI estimate" : "Local estimate"} · {guide.rationale}</small>}
  </span>;
}

export function StudyCard({ item, deadline, update, generate }: {
  item: Assignment; deadline: string; update: (item: Assignment) => void; generate: () => void;
}) {
  const [editing, setEditing] = useState(false);
  const [notes, setNotes] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState(false);
  const guide = studyGuide(item);
  async function download() {
    setBusy(true);
    setError(false);
    try {
      const { downloadGuide } = await import("../study-pdf");
      await downloadGuide(item, deadline);
    } catch { setError(true); }
    finally { setBusy(false); }
  }
  return <section>
    <div className="section-heading"><h2 className="group-heading">Study guide</h2>
      <button className="text-button" onClick={() => { setNotes(item.notes ?? ""); setEditing(true); }}>
        {item.notes ? "Edit material" : "Add material"}
      </button>
    </div>
    <div className="group card-body compact-stack">
      <Overview item={item} full />
      <details className="guide-notes">
        <summary>{item.guide ? "Concepts and worked example" : "How to approach this task"}</summary>
        {guide.concepts.map((text, index) => <p className="instructions" key={index}>{text}</p>)}
        {guide.example && <p className="instructions"><b>Example</b> · {guide.example}</p>}
      </details>
      {guide.missing.map((text, i) => <p key={i} className="muted small">{text}</p>)}
      {item.notes && <details className="guide-notes"><summary>Your study material</summary><p className="instructions">{item.notes}</p></details>}
      <div className="button-row">
        <button className="primary-button" onClick={download} disabled={busy}>{busy ? "Preparing PDF…" : "Download PDF"}</button>
        <button className="secondary-button" onClick={generate}>Plan with AI</button>
      </div>
      {error && <p role="alert">Couldn’t create the PDF. Reload and try again.</p>}
    </div>
    {editing && <Modal title="Study material" onClose={() => setEditing(false)}>
      <form className="form-fields" onSubmit={e => {
        e.preventDefault();
        update({ ...item, notes: notes.trim(), guide: notes.trim() === (item.notes ?? "") ? item.guide : undefined });
        setEditing(false);
      }}>
        <label>Notes, readings or rubric text<textarea rows={10} value={notes} onChange={e => setNotes(e.target.value)} /></label>
        <p className="muted small">Pace includes this text in your PDF. Editing it resets the AI summary and complexity estimate.</p>
        <button className="primary-button">Save material</button>
      </form>
    </Modal>}
  </section>;
}
