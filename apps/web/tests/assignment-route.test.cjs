const { test } = require("node:test");
const assert = require("node:assert/strict");
const { resolveRoute, assignmentPath } = require("../app/routes.ts");
const { newWorkspace, importCanvas } = require("../.next/canvas-test/planner.js");

test("Canvas detail routes resolve the stored assignment and its instructions", () => {
  const host = "canvas.example.edu";
  for (const suffix of ["123:456", "123:quiz:789", "123:discussion:987"]) {
    const id = `${host}:${suffix}`;
    const workspace = importCanvas(newWorkspace(), {
      host, importedAt: "2026-12-20T12:00:00Z",
      assignments: [{ id, title: "Read chapter 3", course: "CS 101", dueAt: null,
        url: `https://${host}/courses/123`, submitted: false, instructions: "Read the chapter.\nComplete the practice problems." }],
    });
    const canonical = assignmentPath(id);
    for (const segment of [id, encodeURIComponent(id), encodeURIComponent(encodeURIComponent(id))]) {
      const route = resolveRoute(["inbox", segment], {});
      assert.equal(route.kind, "assignment");
      assert.equal(route.id, id);
      assert.equal(route.href, canonical);
      const assignment = workspace.assignments.find(item => item.id === route.id);
      assert.equal(assignment.instructions, "Read the chapter.\nComplete the practice problems.");
    }
  }
});

test("manual assignment routes preserve session and return path", () => {
  const id = "32dcb3a9-bf44-40a8-acbc-6607a737a01b";
  const from = "/week?day=2026-12-20&view=day";
  const route = resolveRoute(["inbox", id], { session: "study-1", from });
  assert.equal(route.id, id);
  assert.equal(route.session, "study-1");
  assert.equal(route.back, from);
  assert.equal(route.tab, "Week");
  assert.equal(route.href, assignmentPath(id, "study-1", from));
});

test("malformed URL encoding does not crash the planner", () => {
  assert.equal(resolveRoute(["inbox", "%E0%A4"], {}), undefined);
});
