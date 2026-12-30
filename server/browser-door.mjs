// The tab Mercury used last in its browser, or null when none is open, and a token that signs one phone in to OpenClaw's page.
// Runs inside OpenClaw's container (owner-pages.nix). Reason: its commands do the same and need four seconds each to start.
import { issueDeviceBootstrapToken } from "openclaw/plugin-sdk/device-bootstrap";
import { callGatewayFromCli } from "openclaw/plugin-sdk/gateway-runtime";

const ask = (method, params) => callGatewayFromCli(method, { json: true, timeout: "20000" }, params, { scopes: ["operator.admin"] });

// Fails while OpenClaw is still starting, so this comes first
const { tabs } = await ask("browser.request", { method: "GET", path: "/tabs" });
// Any request about a page without saying which gets the one Mercury used last, and this one does the least. It fails when that
// one is closed by now, and then it's the one Chromium lists first, which was in front last
const last = async () => (await ask("browser.request", { method: "GET", path: "/dialogs" }).catch(() => tabs[0])).targetId;
// What `openclaw dashboard` gives an owner's browser
const scopes = ["admin", "approvals", "pairing", "questions", "read", "talk.secrets", "write"].map((right) => `operator.${right}`);
const [tab, { token }] = await Promise.all([
  tabs.length ? last() : null,
  issueDeviceBootstrapToken({ profile: { roles: ["operator"], scopes, purpose: "control-ui-owner" } }),
  // Reason: OpenClaw's page asks these first. The first time after a start each one can hold OpenClaw up for a second or two, and
  // then the page believes there's no browser and stays that way. From OpenClaw 2026.12.24 on, update.status no longer does
  ask("update.status", {}),
  ask("config.get", {}),
  ask("plugins.controlUi.list", {}),
  ask("sessions.list", { limit: 1 }),
]);
console.log(JSON.stringify({ tab, token }));
process.exit();
