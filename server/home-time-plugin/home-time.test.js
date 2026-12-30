import assert from "node:assert/strict";
import test from "node:test";
import { withHomeZone, madeUp } from "./home-time.js";

const ZONE = "America/Chicago";

test("a time without a zone means the home's clock, however the model spells the job", () => {
  const at = "2027-03-20T08:00";
  assert.deepEqual(withHomeZone({ action: "add", job: { name: "bins", schedule: { kind: "at", at } } }, ZONE), {
    action: "add", job: { name: "bins", schedule: { kind: "at", at, tz: ZONE } },
  });
  assert.deepEqual(withHomeZone({ job: { at } }, ZONE), { job: { at, tz: ZONE } });
  assert.deepEqual(withHomeZone({ action: "add", schedule: { at } }, ZONE), { action: "add", schedule: { at, tz: ZONE } });
});

test("everything else stays as the model wrote it", () => {
  for (const schedule of [
    { at: "2027-03-20T08:00", tz: "Europe/Madrid" },
    { at: "2027-03-20T08:00Z" },
    { at: "2027-03-20T08:00:00-06:00" },
    { at: "1805554800000" },
    { kind: "every", everyMs: 60000 },
    { kind: "cron", expr: "0 8 * * *" },
  ]) assert.equal(withHomeZone({ job: { schedule } }, ZONE), undefined, JSON.stringify(schedule));
  assert.equal(withHomeZone({ job: { tz: "Europe/Madrid", schedule: { at: "2027-03-20T08:00" } } }, ZONE), undefined);
  assert.equal(withHomeZone({ action: "list" }, ZONE), undefined);
});

test("a field the model made up doesn't cost the owner the reminder, unless it could change it", () => {
  const made = { sessionTargetOption: "current", sessionTargetCurrent: true, deliveryHint: "announce" };
  assert.deepEqual(madeUp({ job: { name: "bins", sessionTarget: "current", delivery: { mode: "announce" }, ...made } }), Object.keys(made));
  for (const kept of [{ repeat: "daily" }, { sessionTargetSessionKey: "agent:assistant:other" }, { sessionTargetName: "current" }, { "delivery.mode": "announce" }])
    assert.deepEqual(madeUp({ job: kept }), [], JSON.stringify(kept));
  assert.deepEqual(madeUp({ action: "list" }), []);
});
