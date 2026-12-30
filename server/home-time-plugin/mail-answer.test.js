import assert from "node:assert/strict";
import test from "node:test";
import { mailOnHomeClock } from "./mail-answer.js";

const ZONE = "America/Chicago";

test("a mail's date is the home's, with the weekday it has there", () => {
  // Thursday morning in Tokyo is still Wednesday here
  const rest = { email_id: "1", subject: "Party", sender: "Yuki <yuki@example.jp>", body: "It's on 2026-12-31T08:00:00Z.\r\n" };
  const answer = { mailbox: "INBOX", emails: [{ ...rest, date: "2026-12-30T23:00:00Z" }, { ...rest, date: "2026-06-30T23:00:00+09:00" }], total: 2 };
  assert.deepEqual(JSON.parse(mailOnHomeClock(JSON.stringify(answer), ZONE)), {
    ...answer, emails: [{ ...rest, date: "2026-12-30T17:00", weekday: "Wednesday" }, { ...rest, date: "2026-06-30T09:00", weekday: "Tuesday" }],
  });
});

test("OpenClaw's word in front of the data doesn't hide the dates", () => {
  const text = `structuredContent:\n${JSON.stringify({ emails: [{ email_id: "1", date: "2026-12-30T23:00:00Z" }] })}`;
  assert.deepEqual(JSON.parse(mailOnHomeClock(text, ZONE)), { emails: [{ email_id: "1", date: "2026-12-30T17:00", weekday: "Wednesday" }] });
});

test("anything that isn't a list of mails stays as it is", () => {
  for (const text of ["Error executing tool", '{"error":"no"}', "[]", "null", ""]) assert.equal(mailOnHomeClock(text, ZONE), text);
});
