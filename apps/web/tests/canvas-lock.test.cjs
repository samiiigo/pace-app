const { test } = require("node:test");
const assert = require("node:assert/strict");
const { connectionKey, coversRefresh, withCanvasRefreshLock } = require("../.next/canvas-test/canvas-sync-lock.js");

const connection = { host: "canvas.txstate.edu", accountId: "123", courseIds: ["2", "1"], importedAt: "2026-12-20T00:00:00Z" };
test("a prior sync cannot satisfy a later reload; a fresh sync can", () => {
  const key = connectionKey(connection);
  assert.equal(coversRefresh({ ...connection, syncStartedAt: 99 }, key, 100), false);
  assert.equal(coversRefresh({ ...connection, syncStartedAt: 100 }, key, 100), true);
  assert.equal(coversRefresh({ ...connection, courseIds: ["1", "2"], syncStartedAt: 101 }, key, 100), true);
  assert.equal(coversRefresh({ ...connection, courseIds: ["1"], syncStartedAt: 101 }, key, 100), false);
  assert.equal(coversRefresh({ ...connection, accountId: "456", syncStartedAt: 101 }, key, 100), false);
});

test("refresh uses an exclusive browser lock and supports cancellation/fallback", async () => {
  const controller = new AbortController();
  const locks = { request: async (name, options, callback) => {
    assert.equal(name, "pace.canvas.refresh.v1");
    assert.equal(options.mode, "exclusive");
    assert.equal(options.signal, controller.signal);
    return callback();
  }};
  assert.equal(await withCanvasRefreshLock(locks, controller.signal, async () => 42), 42);
  assert.equal(await withCanvasRefreshLock(undefined, controller.signal, async () => 43), 43);
  controller.abort();
  await assert.rejects(withCanvasRefreshLock(locks, controller.signal, async () => assert.fail("cancelled work ran")));
});
