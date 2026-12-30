import { atHome, weekdayOf } from "./home-clock.js";

/** Mails as the connector lists or reads them, each with its date on the home's clock and the weekday. Any other text stays as it is. */
export function mailOnHomeClock(text, timeZone) {
  // OpenClaw puts this in front of an answer that came as data
  const json = text.replace(/^structuredContent:\n/, "");
  let answer;
  try { answer = JSON.parse(json); } catch { return text; } // the connector's word that something went wrong
  if (!Array.isArray(answer?.emails) || !answer.emails.every((mail) => mail?.date)) return text;
  return JSON.stringify({ ...answer, emails: answer.emails.map((mail) => {
    const date = atHome(mail.date, timeZone);
    return { ...mail, date, weekday: weekdayOf(date) };
  }) });
}
