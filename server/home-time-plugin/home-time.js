const LOCAL = /^\s*\d{4}-\d\d-\d\d(T\d\d:\d\d(:\d\d(\.\d+)?)?)?\s*$/i;
const isObject = (value) => typeof value === "object" && value !== null;

/** The automations call with the home's zone beside a one-time job's time, or undefined if there's nothing to add. */
export function withHomeZone(params, tz) {
  // Reason: small models leave out "job" or "schedule" and put the fields one level up, and OpenClaw takes that too
  const job = isObject(params.job) ? params.job : params;
  const { schedule } = job;
  if (job.tz || schedule?.tz) return;
  const add = (part) => (isObject(part) && LOCAL.test(part.at) ? { ...part, tz } : undefined);
  const changed = add(job) ?? (add(schedule) && { ...job, schedule: add(schedule) });
  if (!changed) return;
  return job === params ? changed : { ...params, job: changed };
}

/** The names of the fields the model made up beside "sessionTarget" and "delivery" that only say what OpenClaw does anyway.
 *  OpenClaw now orders the fields so that a model needn't make any up: this goes once 30 reminders with the home's own model
 *  come without one. */
export function madeUp(params) {
  if (!isObject(params.job)) return []; // OpenClaw puts back what a hook takes out one level up
  // Reason: anything else must still be refused. A made-up field about the time would bring the reminder at the wrong one,
  // and one with another chat's key would have sent it there. OpenClaw repairs "sessionTargetName" itself
  return Object.entries(params.job)
    .filter(([key, value]) => key !== "sessionTargetName" && /^(sessionTarget|delivery)\w+$/.test(key) && ["current", "announce", true].includes(value))
    .map(([key]) => key);
}
