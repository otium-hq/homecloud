// Times and weekdays for what a connector answers in UTC.
/** A moment on the home's clock, like 2027-03-08T19:00. */
// Swedish writes a time as 2027-03-08 19:00
export const atHome = (utc, timeZone) => new Intl.DateTimeFormat("sv-SE", { timeZone, dateStyle: "short", timeStyle: "short" }).format(new Date(utc)).replace(" ", "T");
/** The weekday of a time that's already on the home's clock. Reason: small models get weekdays wrong. */
// A date alone is midnight UTC, so its weekday is read there
export const weekdayOf = (home) => new Date(home.slice(0, 10)).toLocaleDateString("en-US", { weekday: "long", timeZone: "UTC" });
