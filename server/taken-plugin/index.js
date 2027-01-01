// After a power cut OpenClaw goes on with some of the messages from before it, and the home asks the owner again for the rest.
// Only OpenClaw knows which is which, so here each chat message it takes becomes a line, "LOGIN EVENT_ID". agent-keys.sh
// removes the file before each start, and `otium-chat missed` reads it.
import fs from "node:fs";

const TAKEN = "/home/node/.openclaw/otium-taken";

export default {
  id: "otium-taken",
  name: "Taken",
  description: "Writes down which chat messages OpenClaw has taken since it started",
  register(api) {
    // Reason: the agent's read receipts can't say it. Synapse drops a second one for the same message, and that's what comes
    // when OpenClaw takes up again what it had begun before the cut
    api.on("message_received", (_event, { channelId, accountId, messageId }) => {
      if (channelId === "matrix") fs.appendFileSync(TAKEN, `${accountId} ${messageId}\n`);
    });
  },
};
