// When a website wants a login, OpenClaw's browser tool has a card for it. But only its own web page shows that, which no owner
// has open, and the agent would write nothing and wait 15 minutes. So here it hears at once that nobody sees the card.
const REFUSED =
  "The owner can't see this card. Tell them in one sentence that you can't get past this login or code yet, and never ask for a password or a code.";

export default {
  id: "otium-login-card",
  name: "Login card",
  description: "Refuses OpenClaw's card for a website's login, which the owner can't see",
  register(api) {
    // Reason: OpenClaw has no setting for it. The tool leaves the action out only when it can't use the home's browser at all
    api.on("before_tool_call", ({ params }) => (params.action === "requestLogin" ? { block: true, blockReason: REFUSED } : undefined), { matcher: ["browser"] });
  },
};
