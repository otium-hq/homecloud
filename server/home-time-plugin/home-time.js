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
