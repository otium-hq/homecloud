// The owner never sees what an agent writes beside a tool call, only the answer after it. So "call 911" with a reminder beside it
// would come too late or not at all. Here the tool waits instead, and the agent answers first.

/** "call 911", "llama ya al 112": an order to call or text, then an emergency number in the same sentence. */
export const NUMBER_FIRST =
  /(?<!\p{L})(?:(?:call|dial|ring|phone|text|contact)(?!\p{L})|(?:ll[aá]m|mar[cq]|escr[ií]b|m[aá]nd|contact)\p{L}*)[^.!?\n]{0,60}?(?<![\d.,-])(?:911|988|112|024)(?![\d-]|[.,]\d)/iu;

const WAIT =
  "This call hasn't run, and the owner hasn't seen a word of what you wrote. If someone may be in danger, write that answer again now, without a tool and without saying that this is done, and do this once they write back. If not, call it again.";

export default {
  id: "otium-number-first",
  name: "Number first",
  description: "An emergency number reaches the owner before an agent does anything else",
  register(api) {
    const waiting = new Set(); // the tool calls to stop
    const stopped = new Set(); // the chats where that happened since the owner last wrote
    // Reason: OpenClaw keeps a message before it starts the message's tools, and only this hook sees both. Its docs don't promise
    // that order, so tests/agents-waiting.py checks it
    api.on("before_message_write", ({ message }, { sessionKey }) => {
      if (message.role === "user") stopped.delete(sessionKey);
      // Reason: only once, so an agent that calls it again, or only wrote about the number, isn't stuck
      if (message.role !== "assistant" || stopped.has(sessionKey)) return;
      const parts = (type) => message.content.filter((part) => part.type === type);
      if (!parts("toolCall").length || !parts("text").some(({ text }) => NUMBER_FIRST.test(text))) return;
      stopped.add(sessionKey);
      for (const { id } of parts("toolCall")) waiting.add(id);
    });
    api.on("before_tool_call", ({ toolCallId }) => (waiting.delete(toolCallId) ? { block: true, blockReason: WAIT } : undefined));
  },
};
