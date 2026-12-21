const { test } = require("node:test");
const assert = require("node:assert/strict");
const { readCanvasStream, CanvasRequestError } = require("../.next/canvas-test/canvas-client.js");

const course = { type: "course", host: "canvas.txstate.edu", accountId: "123", courseId: "1",
  completed: 1, total: 1, assignments: [{ id: "1", title: "Math — π", courseId: "1" }] };
const complete = { type: "complete", count: 1, snapshot: { host: course.host, accountId: course.accountId, courseIds: ["1"], assignments: [] } };

function stream(...events) {
  const bytes = new TextEncoder().encode(events.map(event => JSON.stringify(event) + "\n").join(""));
  return new Response(new ReadableStream({ start(controller) {
    // Deliberately split frames and multibyte Unicode across tiny chunks.
    for (let i = 0; i < bytes.length; i += 3) controller.enqueue(bytes.slice(i, i + 3));
    controller.close();
  }}), { headers: { "Content-Type": "application/x-ndjson" } });
}

test("progressive course frames arrive before the completed metadata", async () => {
  const updates = [];
  const result = await readCanvasStream(stream(course, complete), value => updates.push(value));
  assert.deepEqual(updates, [course]);
  assert.deepEqual(result, { snapshot: complete.snapshot, count: 1 });
});

test("a partial stream cannot be mistaken for a successful refresh", async () => {
  const updates = [];
  await assert.rejects(readCanvasStream(stream(course), value => updates.push(value)), /ended early/);
  assert.equal(updates.length, 1);
  await assert.rejects(readCanvasStream(stream(course, { type: "error", error: "Token expired", status: 401, code: "CANVAS_TOKEN_INVALID" }), () => {}),
    error => error instanceof CanvasRequestError && error.status === 401);
  await assert.rejects(readCanvasStream(stream(course, { ...complete, count: 2 }), () => {}), /ended early/);
});

test("normal JSON snapshots from older APIs are still accepted", async () => {
  const snapshot = { ...complete.snapshot, assignments: course.assignments };
  const response = new Response(JSON.stringify(snapshot), { headers: { "Content-Type": "application/json" } });
  assert.deepEqual(await readCanvasStream(response, () => assert.fail("no course frames")), { snapshot, count: 1 });
});
