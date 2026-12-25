const test = require("node:test");
const assert = require("node:assert/strict");
const { loadWorkspace, newWorkspace, scopedWorkspaceKey, workspaceKey } = require("../.next/canvas-test/planner.js");

test("signed-in workspaces never adopt anonymous or other accounts' coursework", () => {
  const saved = new Map();
  global.localStorage = { getItem: key => saved.get(key) ?? null };
  try {
    saved.set(workspaceKey, JSON.stringify({ ...newWorkspace(), ready: true, profile: { name: "Preview", institution: "" } }));
    saved.set(scopedWorkspaceKey("alice"), JSON.stringify({ ...newWorkspace(), ready: true, profile: { name: "Alice", institution: "" } }));
    assert.equal(loadWorkspace("alice").profile.name, "Alice");
    assert.equal(loadWorkspace("bob").ready, false);
    assert.equal(loadWorkspace().profile.name, "Preview");
  } finally { delete global.localStorage; }
});
