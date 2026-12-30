// A website with a login that lasts, for Mercury's browser. It keeps no list of who's in: the cookie is all there is. A tap anywhere is in its field.
import http from "node:http";

http.createServer((req, res) => {
  const url = new URL(req.url, "http://shop");
  const name = url.searchParams.get("name") ?? /name=(\w+)/.exec(req.headers.cookie)?.[1];
  res.writeHead(200, { "content-type": "text/html", ...(name && { "set-cookie": `name=${name}; Max-Age=86400; Path=/; HttpOnly` }) });
  res.end(name ? `<h1>Welcome back, ${name}</h1>` : `<h1>Who are you?</h1><form><label style="position:fixed;inset:0;padding-top:5em">Name <input name="name"></label></form>`);
}).listen(9002);
