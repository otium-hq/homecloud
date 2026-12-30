import { atHome, weekdayOf } from "./home-clock.js";

/** Appointments as list_events answers them, on the home's clock and with the weekday. Any other text stays as it is. */
export function fromUtc(text, timeZone) {
  let events;
  try { events = JSON.parse(text); } catch { return text; } // a note about a calendar that couldn't be read
  if (!Array.isArray(events) || !events.length || !events.every((event) => event?.start)) return text;
  return JSON.stringify(events.map(({ start, end, ...event }) => {
    const [from, to] = event.wholeDay ? [start, end] : [atHome(start, timeZone), end && atHome(end, timeZone)];
    return { weekday: weekdayOf(from), start: from, end: to, ...event };
  }));
}
