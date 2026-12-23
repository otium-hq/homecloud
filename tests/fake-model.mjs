// A stand-in for a hosted model: speaks /v1/chat/completions, and only to the right key.
import http from "node:http";
http.createServer((req, res) => {
  let body = "";
  req.on("data", (part) => (body += part));
  req.on("end", () => {
    if (req.headers.authorization !== "Bearer model-secret") return res.writeHead(401).end("{}");
    const { model, stream } = JSON.parse(body || "{}");
    const chunk = (choice) => ({ id: "1", created: 1, model, choices: [{ index: 0, ...choice }] });
    if (!stream) {
      res.writeHead(200, { "content-type": "application/json" });
      return res.end(JSON.stringify({ ...chunk({ message: { role: "assistant", content: "smoke-ok" }, finish_reason: "stop" }), object: "chat.completion" }));
    }
    res.writeHead(200, { "content-type": "text/event-stream" });
    for (const choice of [{ delta: { role: "assistant", content: "smoke-ok" }, finish_reason: null }, { delta: {}, finish_reason: "stop" }])
      res.write(`data: ${JSON.stringify({ ...chunk(choice), object: "chat.completion.chunk" })}\n\n`);
    res.end("data: [DONE]\n\n");
  });
}).listen(9000);
