const { test } = require("node:test");
const assert = require("node:assert/strict");
const { studyGuide, checklist, studySource } = require("../.next/canvas-test/study.js");
const { newWorkspace, importCanvas } = require("../.next/canvas-test/planner.js");

const item = {
  id: "work", title: "Project", course: "Computing",
  instructions: "Welcome!\nImplement a queue. Run three tests. See the attached rubric.",
  steps: [], estimate: null, done: false, due: null,
};

test("local guide extracts actions and bounds the complexity meter", () => {
  const guide = studyGuide(item);
  assert.equal(guide.summary, "Implement a queue. Run three tests.");
  assert.ok(guide.missing.length);
  assert.equal(checklist(item).length, 2);
  const large = { ...item, steps: Array(8).fill({ title: "test" }), estimate: 300 };
  assert.equal(studyGuide(large).complexity, 10);
  const draft = { ...item, title: "Read", instructions: "", notes: "Algorithm handout" };
  assert.ok(studyGuide(draft).complexity < guide.complexity);
  assert.ok(studyGuide(draft).summary.includes(draft.title));
  assert.ok(studyGuide(draft).missing.length);
  assert.ok(studySource(draft).includes(draft.notes));
});

test("Canvas updates keep local material and clear outdated AI summaries", () => {
  const snapshot = { host: "canvas.txstate.edu", importedAt: "2026-12-20T12:00:00Z", assignments: [
    { ...item, url: "https://canvas.txstate.edu/courses/1/assignments/1", submitted: false },
  ] };
  const initial = importCanvas(newWorkspace(), snapshot);
  initial.assignments[0].guide = { ...studyGuide(item), summary: "Saved AI notes" };
  initial.assignments[0].notes = "Rubric text";
  const stable = importCanvas(initial, snapshot);
  assert.equal(studyGuide(stable.assignments[0]).summary, "Saved AI notes");
  const updated = importCanvas(stable, { ...snapshot, assignments: [{ ...snapshot.assignments[0], instructions: "Write a paper." }] });
  assert.equal(updated.assignments[0].notes, "Rubric text");
  assert.equal(updated.assignments[0].guide, undefined);
  assert.equal(studyGuide(updated.assignments[0]).summary, "Write a paper.");
});
