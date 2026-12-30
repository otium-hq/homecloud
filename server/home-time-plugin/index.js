// "Remind me at 8" means 8 at home. OpenClaw reads a one-time job's time as UTC when the model names no zone.
// The calendar refuses a time without an offset, and keeps a repeating appointment's hour only when it knows the zone.
// OpenClaw also refuses a job with a field it doesn't know, and small models make some up.
import { wrapExternalContent } from "openclaw/plugin-sdk/security-runtime";
import { fromUtc } from "./calendar-answer.js";
import { daysOnHomeClock, onHomeClock } from "./calendar-time.js";
import { withHomeZone, madeUp } from "./home-time.js";
import { mailOnHomeClock } from "./mail-answer.js";

export default {
  id: "otium-home-time",
  name: "Home time",
  description: "Reads a reminder's or an appointment's time on the home's clock",
  register(api) {
    // home.env brings the container the home's TZ
    api.on("before_tool_call", ({ params }) => {
      const dropped = madeUp(params);
      if (dropped.length) {
        api.logger.info(`dropped from a reminder: ${dropped.join(", ")}`);
        params = { ...params, job: Object.fromEntries(Object.entries(params.job).filter(([key]) => !dropped.includes(key))) };
      }
      const changed = withHomeZone(params, process.env.TZ) ?? (dropped.length ? params : undefined);
      return changed && { params: changed };
    }, { matcher: ["automations"] });
    api.on("before_tool_call", ({ params }) => {
      const changed = onHomeClock(params, process.env.TZ);
      return changed && { params: changed };
    }, { matcher: ["calendar__create_event", "calendar__update_event"] });
    api.on("before_tool_call", ({ params }) => ({ params: daysOnHomeClock(params, process.env.TZ) }), { matcher: ["calendar__list_events"] });
    // It answers in UTC, and small models get the hour or the day wrong
    api.registerAgentToolResultMiddleware(({ result }) => ({
      result: { ...result, content: result.content.map((part) => (part.type === "text" ? { ...part, text: fromUtc(part.text, process.env.TZ) } : part)) },
    }), { matcher: ["calendar__list_events"] });
    // Anyone can write the owner a mail, also one that gives Mercury orders. OpenClaw marks a web page as someone else's
    // words, but not what a connector answers, so mail gets the same mark here. That the mailbox can't be reached is nobody's mail
    api.registerAgentToolResultMiddleware(({ result, isError }) => isError ? undefined : {
      result: { ...result, content: result.content.map((part) => (part.type === "text" ? { ...part, text: wrapExternalContent(mailOnHomeClock(part.text, process.env.TZ), { source: "email" }) } : part)) },
    }, { matcher: ["mail__list_emails_metadata", "mail__get_emails_content"] });
  },
};
