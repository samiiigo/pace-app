const { test } = require("node:test");
const assert = require("node:assert/strict");
const { newWorkspace, importCanvas, mergeCanvasCourse } = require("../.next/canvas-test/planner.js");

const host = "canvas.txstate.edu";
const id = host + ":101:1";
const accountId = "123";
const item = {
  id, title: "Assignment", course: "CS 101", dueAt: "2026-12-20T12:00:00Z",
  url: "https://canvas.txstate.edu/courses/101/assignments/1",
  submitted: false, instructions: "Old instructions", courseId: "101",
  kind: "assignment", submissionStatus: "not_submitted",
};
const snapshot = { host, accountId, courseIds: ["101"], importedAt: "2026-12-19T12:00:00Z", assignments: [item] };

test("refresh changes only source fields and preserves planner state", () => {
  const original = importCanvas(newWorkspace(), snapshot);
  original.assignments[0].estimate = 90;
  original.assignments[0].steps = [{ id: "step", title: "Read", done: true }];
  original.assignments[0].done = false;
  original.sessions = [{ id: "session", assignmentId: id, start: 42, minutes: 60, pinned: true, done: true }];
  original.activeFocus = { target: { assignmentId: id }, runningSince: 42, elapsed: 0 };
  original.effort = [{ id: "effort", assignmentId: id }];
  original.assignments.push({ ...original.assignments[0], id: "manual" });

  const refreshed = importCanvas(original, {
    ...snapshot, importedAt: "2026-12-19T13:00:00Z",
    assignments: [{ ...item, title: "Updated", dueAt: "2026-12-22T10:00:00Z",
      instructions: "New instructions", submitted: true, submissionStatus: "graded" }],
  });
  assert.equal(refreshed.assignments.length, 2);
  assert.equal(refreshed.assignments[0].title, "Updated");
  assert.equal(refreshed.assignments[0].instructions, "New instructions");
  assert.equal(refreshed.assignments[0].due, Date.parse("2026-12-22T10:00:00Z"));
  assert.equal(refreshed.assignments[0].canvas.submissionStatus, "graded");
  assert.equal(refreshed.assignments[0].done, false);
  assert.equal(refreshed.assignments[0].estimate, 90);
  assert.deepEqual(refreshed.assignments[0].steps, original.assignments[0].steps);
  assert.deepEqual(refreshed.sessions, original.sessions);
  assert.deepEqual(refreshed.activeFocus, original.activeFocus);
  assert.deepEqual(refreshed.effort, original.effort);
  assert.equal(importCanvas(refreshed, { ...snapshot, assignments: [] }).assignments.length, 2);
});

test("wrong account cannot replace source records", () => {
  const workspace = importCanvas(newWorkspace(), snapshot);
  assert.throws(() => importCanvas(workspace, { ...snapshot, accountId: "456" }), /original Canvas account/);
  assert.equal(workspace.assignments.length, 1);
});

test("legacy IDs and instructions survive the older snapshot format", () => {
  const legacy = importCanvas(newWorkspace(), {
    host, importedAt: snapshot.importedAt, assignments: [{ ...item, instructions: undefined }],
  });
  legacy.assignments[0].instructions = "Local instructions";
  const refreshed = importCanvas(legacy, { ...snapshot, assignments: [{ ...item, instructions: null }] });
  assert.equal(refreshed.assignments[0].instructions, "Local instructions");
  assert.equal(refreshed.assignments[0].id, id);
  assert.equal(refreshed.import.accountId, accountId);
});

test("a standalone quiz becoming graded keeps its local identity and study session", () => {
  const quizId = host + ":101:quiz:20";
  const quiz = { ...item, id: quizId, kind: "quiz", sourceIds: [quizId] };
  const workspace = importCanvas(newWorkspace(), { ...snapshot, assignments: [quiz] });
  workspace.assignments[0].estimate = 30;
  workspace.sessions = [{ id: "study", assignmentId: quizId, start: 45, minutes: 30, done: false }];
  const graded = { ...quiz, id, sourceIds: [id, quizId], submissionStatus: "submitted", submitted: true };
  let refreshed = importCanvas(workspace, { ...snapshot, assignments: [graded] });
  refreshed = importCanvas(refreshed, { ...snapshot, assignments: [graded] });
  assert.equal(refreshed.assignments.length, 1);
  assert.equal(refreshed.assignments[0].id, quizId);
  assert.equal(refreshed.assignments[0].estimate, 30);
  assert.equal(refreshed.sessions[0].assignmentId, quizId);
  assert.equal(refreshed.assignments[0].canvas.submissionStatus, "submitted");
});

test("new coursework appears on reload and deselected course progress is retained", () => {
  const { selectedAssignments, activeSessions } = require("../.next/canvas-test/planner.js");
  const workspace = importCanvas(newWorkspace(), snapshot);
  workspace.assignments[0].estimate = 45;
  workspace.sessions = [{ id: "study", assignmentId: id, start: 45, minutes: 30, done: false }];
  const newItem = { ...item, id: host + ":101:2", title: "New assignment" };
  const anotherCourse = { ...item, id: host + ":102:5", courseId: "102", course: "CS 102" };
  const refreshed = importCanvas(workspace, { ...snapshot, assignments: [item, newItem] });
  assert.equal(refreshed.assignments.length, 2);
  assert.equal(refreshed.assignments[1].title, "New assignment");
  assert.equal(refreshed.assignments[0].estimate, 45);
  const selected = importCanvas(refreshed, { ...snapshot, courseIds: ["102"], assignments: [anotherCourse] });
  assert.deepEqual(selectedAssignments(selected).map(a => a.id), [anotherCourse.id]);
  assert.equal(activeSessions(selected).length, 0);
  assert.equal(selected.assignments.length, 3);
  const reselected = importCanvas(selected, { ...snapshot, assignments: [item, newItem] });
  assert.equal(selectedAssignments(reselected).length, 2);
  assert.equal(activeSessions(reselected).length, 1);
  assert.equal(reselected.assignments[0].estimate, 45);
});

test("progressive refresh preserves last successful sync and skips unchanged records", () => {
  const original = importCanvas(newWorkspace(), snapshot);
  original.assignments[0].estimate = 45;
  const update = { type: "course", host, accountId, courseId: "101", completed: 1, total: 2, assignments: [item] };
  assert.equal(mergeCanvasCourse(original, update), original);
  const next = mergeCanvasCourse(original, { ...update, assignments: [{ ...item, title: "Edited" }] });
  assert.equal(next.import, original.import);
  assert.equal(next.assignments[0].estimate, 45);
  assert.equal(next.assignments[0].title, "Edited");
  assert.equal(mergeCanvasCourse(next, { ...update, assignments: [] }), next);
  assert.throws(() => mergeCanvasCourse(original, { ...update, accountId: "456" }), /unexpected course/);
  assert.throws(() => mergeCanvasCourse(original, { ...update, assignments: [{ ...item, courseId: "102" }] }), /unexpected course/);
});
