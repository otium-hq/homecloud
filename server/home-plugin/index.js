// Two tools, home_backup and home_update: each passes a few words to the home server's agent door (server/agent-door.sh) and
// returns its answer. The rules are the server's, not this file's: any agent with a shell can open the same socket.
import net from "node:net";

const DOOR = "/run/agent-door/ask";

const ask = (lines) =>
  new Promise((resolve, reject) => {
    let answer = "";
    // Reason: allowHalfOpen, because the server answers after we've stopped writing
    const door = net.connect({ path: DOOR, allowHalfOpen: true }, () => door.end(lines.join("\n")));
    door.setEncoding("utf8").on("data", (part) => (answer += part)).on("end", () => resolve(answer.trim())).on("error", reject);
  });

const TOOLS = [
  {
    name: "home_backup",
    description:
      "The home's own backup. status: when it last worked, or what's wrong. now: start one. propose: suggest a storage " +
      "service; nothing changes until the owner agrees on the home server itself and types the key there. without-photos: " +
      "after a restore whose photos can't come back, open Immich without them; only when the owner clearly asked for it. The answers " +
      "to status and propose say how; pass that on. Never ask for or accept a storage key, a password or the recovery sheet in chat. " +
      "Tell the owner to make a key that opens only that one bucket.",
    parameters: {
      type: "object",
      additionalProperties: false,
      required: ["action"],
      properties: {
        action: { type: "string", enum: ["status", "now", "propose", "without-photos"] },
        endpoint: { type: "string", description: "For propose: the service's S3 address, like s3.example.com" },
        bucket: { type: "string", description: "For propose: the bucket's name" },
      },
    },
    lines: ({ action, endpoint = "", bucket = "" }) => (action === "propose" ? [action, endpoint, bucket] : [action]),
  },
  {
    name: "home_update",
    description:
      "Updates of the home server and of its router. Both come by themselves at night. look: what runs, whether something newer is " +
      "ready, and how the last one went; it changes nothing. start: have it now, when the owner asked for that; they don't need to " +
      "confirm it again. It begins 2 minutes after the answer, so pass on right away what will be away. The home itself tells " +
      "the owner in chat when it's back, and how it went.",
    parameters: {
      type: "object",
      additionalProperties: false,
      required: ["what", "action"],
      properties: { what: { type: "string", enum: ["home", "router"] }, action: { type: "string", enum: ["look", "start"] } },
    },
    lines: ({ what, action }) => ["update", what, action],
  },
];

export default {
  id: "otium-home",
  name: "The home itself",
  description: "Ask the home server about its backup and its updates",
  register(api) {
    for (const { lines, ...tool } of TOOLS) {
      const execute = async (_id, input) => {
        const answer = await ask(lines(input));
        return { content: [{ type: "text", text: answer }], details: { answer } };
      };
      // Reason: no other agent needs them, and here a tool's "optional" flag doesn't keep them from it
      api.registerTool(({ agentId }) => (agentId === "engineer" ? { ...tool, execute } : null), { name: tool.name, workspaceAccess: false });
    }
  },
};
