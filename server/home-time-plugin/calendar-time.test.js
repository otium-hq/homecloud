import assert from "node:assert/strict";
import test from "node:test";
import { daysOnHomeClock, onHomeClock } from "./calendar-time.js";

const ZONE = "America/Chicago";

test("a plain time is the home's, with the offset of that date and not of today", () => {
  assert.deepEqual(onHomeClock({ summary: "Choir", start: "2027-06-07T19:00", end: "2027-06-07T20:00:00", recurrenceRule: { freq: "WEEKLY", until: "2027-12-06T19:00:00" } }, ZONE), {
    summary: "Choir", start: "2027-06-07T19:00:00-05:00", end: "2027-06-07T20:00:00-05:00",
    recurrenceRule: { freq: "WEEKLY", until: "2027-12-06T19:00:00-06:00" }, timeZone: ZONE,
  });
  // The hour before and after the clocks change, and a zone without an offset
  assert.equal(onHomeClock({ start: "2027-03-14T01:30:00" }, ZONE).start, "2027-03-14T01:30:00-06:00");
  assert.equal(onHomeClock({ start: "2027-03-14T03:30:00" }, ZONE).start, "2027-03-14T03:30:00-05:00");
  assert.equal(onHomeClock({ start: "2027-01-04T09:00:00" }, "Europe/London").start, "2027-01-04T09:00:00+00:00");
});

test("an offset the model gave stays, and the zone beside it lets the calendar refuse a wrong one", () => {
  const start = "2027-06-07T19:00:00-06:00";
  assert.deepEqual(onHomeClock({ start }, ZONE), { start, timeZone: ZONE });
  assert.deepEqual(onHomeClock({ start: "2027-06-07T19:00:00", timeZone: "Europe/Madrid" }, ZONE), { start: "2027-06-07T19:00:00+02:00", timeZone: "Europe/Madrid" });
});

test("whole days and changes to other things stay as the model wrote them", () => {
  for (const params of [{ uid: "x", summary: "Choir" }, { start: "2027-06-07", end: "2027-06-08", wholeDay: true }])
    assert.equal(onHomeClock(params, ZONE), undefined, JSON.stringify(params));
});

test("a day to look at starts and ends at the home's midnight, and the last day counts", () => {
  assert.deepEqual(daysOnHomeClock({ start: "2027-01-12", end: "2027-01-12" }, ZONE), { start: "2027-01-12T00:00:00-06:00", end: "2027-01-13T00:00:00-06:00" });
  // The clocks change on the 14th, and a month ends
  assert.deepEqual(daysOnHomeClock({ start: "2027-03-14", end: "2027-03-31" }, ZONE), { start: "2027-03-14T00:00:00-06:00", end: "2027-04-01T00:00:00-05:00" });
  assert.deepEqual(daysOnHomeClock({ start: "2027-01-12T18:00", end: "2027-01-12T23:00:00Z" }, ZONE), { start: "2027-01-12T18:00:00-06:00", end: "2027-01-12T23:00:00Z" });
});
