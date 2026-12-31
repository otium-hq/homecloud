// "Remind me at 8" means 8 at home. OpenClaw reads a one-time job's time as UTC when the model names no zone.
import { wrapExternalContent } from "openclaw/plugin-sdk/security-runtime";
import { withHomeZone } from "./home-time.js";
import { mailOnHomeClock } from "./mail-answer.js";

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
    // Anyone can write the owner a mail, also one that gives Mercury orders. OpenClaw marks a web page as someone else's
    // words, but not what a connector answers, so mail gets the same mark here. That the mailbox can't be reached is nobody's mail
    api.registerAgentToolResultMiddleware(({ result, isError }) => isError ? undefined : {
      result: { ...result, content: result.content.map((part) => (part.type === "text" ? { ...part, text: wrapExternalContent(mailOnHomeClock(part.text, process.env.TZ), { source: "email" }) } : part)) },
    }, { matcher: ["mail__list_emails_metadata", "mail__get_emails_content"] });
  },
};
