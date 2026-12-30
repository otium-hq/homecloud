import assert from "node:assert/strict";
import test from "node:test";
import { fromUtc } from "./calendar-answer.js";

const ZONE = "America/Chicago";
const read = (events, zone = ZONE) => JSON.parse(fromUtc(JSON.stringify(events), zone));

test("an appointment's times are the home's, with the weekday it has there", () => {
  const rest = { summary: "Choir", uid: "x", calendarUrl: "http://home/ada/calendar/", recurring: true };
  // Monday evening here is Tuesday in UTC; the second one is after the clocks change
  assert.deepEqual(read([
    { start: "2027-03-09T01:00:00.000Z", end: "2027-03-09T02:00:00.000Z", ...rest },
    { start: "2027-03-16T00:00:00.000Z", end: "2027-03-16T01:00:00.000Z", ...rest },
  ]), [
    { weekday: "Monday", start: "2027-03-08T19:00", end: "2027-03-08T20:00", ...rest },
    { weekday: "Monday", start: "2027-03-15T19:00", end: "2027-03-15T20:00", ...rest },
  ]);
  assert.equal(read([{ start: "2027-01-12T23:00:00.000Z", end: "2027-01-12T23:30:00.000Z" }], "Europe/Madrid")[0].start, "2027-01-13T00:00");
});

test("a whole day keeps its date and gets its weekday", () => {
  const trip = { start: "2027-01-14", end: "2027-01-16", wholeDay: true, summary: "Trip" };
  assert.deepEqual(read([trip]), [{ weekday: "Thursday", ...trip }]);
});

test("anything that isn't a list of appointments stays as it is", () => {
  for (const text of ["[]", "Calendar \"Work\" could not be read", '{"error":"no"}', '[{"displayName":"Home"}]', ""])
    assert.equal(fromUtc(text, ZONE), text);
});
