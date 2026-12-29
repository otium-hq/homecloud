// "Remind me at 8" means 8 at home. OpenClaw reads a one-time job's time as UTC when the model names no zone.
import { withHomeZone } from "./home-time.js";

export default {
  id: "otium-home-time",
  name: "Home time",
  description: "Reads a reminder's time on the home's clock",
  register(api) {
    // home.env brings the container the home's TZ
    api.on("before_tool_call", ({ params }) => {
      const changed = withHomeZone(params, process.env.TZ);
      return changed && { params: changed };
    }, { matcher: ["automations"] });
  },
};
