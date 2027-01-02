// A made-up search engine behind the home's SearXNG. It finds the same page for every search, and keeps each search's words
// as a line of /var/log/search.
import fs from "node:fs";
import http from "node:http";

http.createServer((req, res) => {
  const q = new URL(req.url, "http://engine").searchParams.get("q");
  fs.appendFileSync("/var/log/search", `${q}\n`);
  res.writeHead(200, { "content-type": "application/json" });
  res.end(JSON.stringify({ results: [{ url: "https://kettles.example.net/descale", title: "Kettle care", content: "Descale it with vinegar." }] }));
}).listen(9003);
