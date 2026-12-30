// "Remind me at 8" means 8 at home. OpenClaw reads a one-time job's time as UTC when the model names no zone.
// It also refuses a job with a field it doesn't know, and small models make some up.
import { withHomeZone, madeUp } from "./home-time.js";

export default {
  id: "otium-home-time",
  name: "Home time",
  description: "Reads a reminder's time on the home's clock",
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
  },
};
