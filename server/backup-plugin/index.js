// One tool, home_backup: passes a word to the home server's agent door (server/agent-door.sh) and returns its answer. The
// rules are the server's, not this file's: any agent with a shell can open the same socket.
import net from "node:net";

const DOOR = "/run/agent-door/backup";

const ask = (lines) =>
  new Promise((resolve, reject) => {
    let answer = "";
    // Reason: allowHalfOpen, because the server answers after we've stopped writing
    const door = net.connect({ path: DOOR, allowHalfOpen: true }, () => door.end(lines.join("\n")));
    door.setEncoding("utf8").on("data", (part) => (answer += part)).on("end", () => resolve(answer.trim())).on("error", reject);
  });

export default {
  id: "otium-backup",
  name: "Home backup",
  description: "Ask the home server about its backup",
  register(api) {
    // Reason: no other agent needs it, and here a tool's "optional" flag doesn't keep it from them
    api.registerTool(
      ({ agentId }) => agentId === "engineer" ? {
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
        async execute(_id, { action, endpoint = "", bucket = "" }) {
          const answer = await ask(action === "propose" ? [action, endpoint, bucket] : [action]);
          return { content: [{ type: "text", text: answer }], details: { answer } };
        },
      } : null,
      { name: "home_backup", workspaceAccess: false },
    );
  },
};
