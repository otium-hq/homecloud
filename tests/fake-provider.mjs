// The model at the end of the line. It does what the message says: each `call TOOL {…}` calls that tool, if it's on offer, with the words after "but first say". The last
// tool's result, or any other message, comes back as "heard: …" (of a reminder that goes off, only its own words). With `take 20 seconds` in it, half of
// that comes after 10 seconds, and the rest after 10 more. Every request it gets is a line in /var/log/provider.
import fs from "node:fs";
import http from "node:http";
import { setTimeout } from "node:timers/promises";

const text = (content) => (typeof content === "string" ? content : (content ?? []).map((part) => part.text ?? "").join("\n"));

// Every call the message asks for, in order. A reminder that goes off quotes the chat before it, and those calls are done
function asked(words, tools) {
  const calls = [];
  if (/^(\[[^\]]*\] )?\[cron:/.test(words)) return calls;
  for (const [, name, rest] of words.matchAll(/call (\w+) (?=(\{[^]*))/g)) {
    if (!tools.includes(name)) continue;
    // The arguments end at the first } that makes it whole
    for (let end = rest.indexOf("}"); end >= 0; end = rest.indexOf("}", end + 1)) {
      try { calls.push({ name, arguments: JSON.stringify(JSON.parse(rest.slice(0, end + 1))) }); break; } catch {}
    }
  }
  return calls;
}

http.createServer((req, res) => {
  let body = "";
  req.on("data", (part) => (body += part));
  req.on("end", async () => {
    const request = JSON.parse(body || "{}");
    fs.appendFileSync("/var/log/provider", JSON.stringify({ agent: req.headers["user-agent"], request }) + "\n");
    const { model, stream, messages = [], tools = [] } = request;
    // OpenClaw's own notes (the redactor may rename it), such as to go on after a restart, can come after what the owner wrote (a helper's result is one too), and it cuts an answer at the time it put before their words
    const note = (message) => message.role === "user" && text(message.content).match(/^(\w+ runtime context:(?![^]*\nA background task completed)|System prompt update\.)|^(\[[^\]]*\] )?Note: The previous agent run was interrupted\.|Continue the \w+ runtime event\.$/);
    const said = messages.filter((message) => ["user", "tool"].includes(message.role) && !note(message));
    const last = said.at(-1);
    const start = said.findLastIndex((message) => message.role === "user");
    const first = text(said[start]?.content).match(/but first say (.*)/)?.[1] ?? null;
    const waits = text(last?.content).startsWith("This call hasn't run"); // number-first-plugin stopped the tool, so the words go out alone
    const call = !waits && asked(text(said[start]?.content), tools.map((tool) => tool.function.name))[said.length - 1 - start];
    const says = call
      ? { role: "assistant", content: first, tool_calls: [{ index: 0, id: `call_${messages.length}`, type: "function", function: call }] }
      : { role: "assistant", content: waits ? first : `heard: ${text(last?.content).match(/^(?:\[[^\]]*\] )?\[cron:[^]*?(.*)\nCurrent time: /)?.[1] ?? text(last?.content).replace(/^\[[^\]]*\] (Conversation info:[^]*?\n```\n\n)?/, "").slice(-1500)}` };
    const finish_reason = says.tool_calls ? "tool_calls" : "stop";
    const chunk = (choice, object) => ({ id: "1", created: 1, model, object, choices: [{ index: 0, ...choice }] });
    if (!stream) {
      res.writeHead(200, { "content-type": "application/json" });
      return res.end(JSON.stringify(chunk({ message: says, finish_reason }, "chat.completion")));
    }
    res.writeHead(200, { "content-type": "text/event-stream" });
    const write = (delta, finish_reason = null) => res.write(`data: ${JSON.stringify(chunk({ delta, finish_reason }, "chat.completion.chunk"))}\n\n`);
    const seconds = Number(text(last?.content).match(/take (\d+) seconds/)?.[1] ?? 0);
    if (seconds) {
      const half = says.content.length / 2;
      await setTimeout(seconds * 500);
      write({ ...says, content: says.content.slice(0, half) });
      await setTimeout(seconds * 500);
      write({ content: says.content.slice(half) });
    } else write(says);
    write({}, finish_reason);
    res.end("data: [DONE]\n\n");
  });
}).listen(9000);
