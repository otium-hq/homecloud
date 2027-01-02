// After a power cut OpenClaw goes on with only some of the messages from before it, and the home asks the owner again for the
// rest. Only OpenClaw knows which is which, so here it notes, per agent: each chat message it takes, "LOGIN EVENT_ID"; that a
// helper works on one, "LOGIN EVENT_ID helper"; that it goes on with what it was answering when it stopped, "LOGIN goes-on";
// and each reminder it sends, "LOGIN EVENT_ID by-itself", since that answers nobody.
// agent-keys.sh keeps the notes over a start, and `otium-chat missed` reads them.
import fs from "node:fs";

const TAKEN = "/home/node/.openclaw/otium-taken";
// What OpenClaw itself notes: which messages it has begun, and what an agent has said and done
const BEGUN = "/home/node/.openclaw/state/openclaw.sqlite-wal";
const history = (agent) => `/home/node/.openclaw/agents/${agent}/agent/openclaw-agent.sqlite-wal`;
// Reason: unflushed, the last seconds of notes are gone after a power cut
const note = (...words) => fs.appendFileSync(TAKEN, `${words.join(" ")}\n`, { flush: true });
const flush = (path) => {
  let file;
  try {
    file = fs.openSync(path);
  } catch (error) {
    // Reason: OpenClaw closes an idle database and the file goes with it, so there's nothing unsaved. An error here would
    // keep the agent from the tool
    if (error.code === "ENOENT") return;
    throw error;
  }
  fs.fsyncSync(file);
  fs.closeSync(file);
};

export default {
  id: "otium-taken",
  name: "Taken",
  description: "Writes down which chat messages OpenClaw has taken since it started, and which it goes on with",
  register(api) {
    // Reason: the agent's read receipts can't say it. Synapse drops a second one for the same message, and that's what comes
    // when OpenClaw takes up again what it had begun before the cut
    api.on("message_received", (_event, { channelId, accountId, messageId }) => {
      if (channelId === "matrix") note(accountId, messageId);
    });
    api.on("subagent_progress", ({ phase, requester }) => {
      if (phase === "started" && requester?.channel === "matrix" && requester.messageId) note(requester.accountId, requester.messageId, "helper");
    });
    // Reason: OpenClaw doesn't wait until its notes are on disk. Cut off before that, it takes the message for new and does
    // everything again, such as a second order, and the agent doesn't know of the first
    api.on("before_tool_call", (_event, { agentId }) => {
      flush(BEGUN);
      flush(history(agentId));
    });
    // Reason: reminders run in sessions of their own, agent:ID:cron:…, and answers never do
    api.on("message_sent", ({ messageId }, { channelId, accountId, sessionKey }) => {
      if (channelId === "matrix" && messageId && /^agent:[^:]+:cron:/.test(sessionKey)) note(accountId, messageId, "by-itself");
    });
    // OpenClaw says this in the chat before it goes on. The answer is all the owner needs, and it has no setting for it
    api.on("message_sending", ({ content }, { channelId, accountId }) => {
      flush(BEGUN);
      if (channelId !== "matrix" || content !== "Resumed after gateway restart.") return;
      note(accountId, "goes-on");
      return { cancel: true };
    });
  },
};
