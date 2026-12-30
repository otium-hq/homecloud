const LOCAL = /^\s*(\d{4}-\d\d-\d\dT\d\d:\d\d)(:\d\d)?(\.\d+)?\s*$/;
const DAY = /^\d{4}-\d\d-\d\d$/;

/** The zone's offset at a moment, as "-05:00". */
function offsetAt(ms, timeZone) {
  const parts = new Intl.DateTimeFormat("en-US", { timeZone, timeZoneName: "longOffset" }).formatToParts(ms);
  return parts.find(({ type }) => type === "timeZoneName").value.slice(3) || "+00:00"; // after "GMT"
}

function withOffset(value, timeZone) {
  const [, minute, second = ":00"] = LOCAL.exec(value) ?? [];
  if (!minute) return value;
  const local = minute + second;
  // Reason: the offset depends on the moment, and the moment on the offset. The second look is right, also on the day the clocks change
  const near = offsetAt(Date.parse(`${local}Z`), timeZone);
  return local + offsetAt(Date.parse(local + near), timeZone);
}

/** An appointment with its times on the home's clock and the zone beside them, or undefined if it has no time of day. */
export function onHomeClock(params, homeZone) {
  // Reason: with the zone the calendar keeps a repeating one's day and hour, and refuses an offset that's wrong on that date
  if (params.wholeDay || !/T/.test(params.start ?? params.end ?? "")) return;
  const timeZone = params.timeZone ?? homeZone;
  const changed = { ...params, timeZone };
  for (const name of ["start", "end"]) if (params[name]) changed[name] = withOffset(params[name], timeZone);
  const { recurrenceRule } = params;
  if (recurrenceRule?.until) changed.recurrenceRule = { ...recurrenceRule, until: withOffset(recurrenceRule.until, timeZone) };
  return changed;
}

/** The span to list appointments in, on the home's clock. */
export function daysOnHomeClock(params, homeZone) {
  // Reason: the calendar reads a plain date as midnight UTC, and the owner's evening would be missing
  const at = (value, days) => {
    if (!DAY.test(value)) return withOffset(value, homeZone);
    const day = new Date(Date.parse(value) + days * 86_400_000).toISOString().slice(0, 10);
    return withOffset(`${day}T00:00:00`, homeZone);
  };
  return { ...params, start: at(params.start, 0), end: at(params.end, 1) }; // "until Sunday" means Sunday too
}
