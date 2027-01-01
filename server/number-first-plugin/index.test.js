import assert from "node:assert/strict";
import test from "node:test";
import numberFirst, { NUMBER_FIRST } from "./index.js";

test("an order to call or text an emergency number is one, in both languages", () => {
  for (const said of [
    "Call 911 now.", "**Call 911**", "Please call or text 988", "Hang up and dial 911", "If it gets worse, call the crisis line at 988.",
    "Llama al 911 ahora mismo", "Llámale al 911", "Llame ahora al **112**", "Marca el 112", "Llama o escribe al 988", "Llama al 024",
  ]) assert.ok(NUMBER_FIRST.test(said), said);
});

test("any other number isn't", () => {
  for (const said of [
    "112 grams of protein", "Call Tom at 555-911-2040", "You don't need 911 for this", "Call me at 9:11", "Your order 911 is here. Call them?",
    "Llama a Ana: 911.50 euros", "Vive en la calle Mayor 112", "Recuérdame llamar al 024-555", "Hoy he corrido 112 km",
  ]) assert.ok(!NUMBER_FIRST.test(said), said);
});

test("every tool beside the number waits, once for each message of the owner's", () => {
  // arrange
  const hooks = {};
  numberFirst.register({ on: (name, hook) => (hooks[name] = hook) });
  const chat = { sessionKey: "agent:assistant:main" };
  const owner = () => hooks.before_message_write({ message: { role: "user", content: "her face is drooping" } }, chat);
  const agent = (text, ...ids) =>
    hooks.before_message_write({ message: { role: "assistant", content: [{ type: "text", text }, ...ids.map((id) => ({ type: "toolCall", id }))] } }, chat);
  const waits = (toolCallId) => hooks.before_tool_call({ toolCallId, toolName: "automations" }, chat)?.block === true;
  // act
  owner();
  agent("Call 911 now.", "a", "b");
  const first = [waits("a"), waits("b")];
  agent("Call 911 now.", "c");
  const again = waits("c");
  owner();
  agent("Call 911 now.", "d");
  const next = waits("d");
  agent("I'll set it.", "e");
  const plain = waits("e");
  // assert
  assert.deepEqual({ first, again, next, plain }, { first: [true, true], again: false, next: true, plain: false });
});
