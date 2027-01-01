// Run by `nix flake check`, where none of OpenClaw's files exist.
import assert from "node:assert/strict";
import test from "node:test";
import plugin from "./index.js";

test("a tool runs although OpenClaw has closed its databases", () => {
  const hooks = {};
  plugin.register({ on: (name, hook) => (hooks[name] = hook) });
  assert.doesNotThrow(() => hooks.before_tool_call({}, { agentId: "engineer" }));
  assert.doesNotThrow(() => hooks.before_tool_call({}, {}));
});
