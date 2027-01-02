# The part of tests/agents.nix about web search: the home's own SearXNG, with a made-up engine behind it on the phone.
with part("an agent searches the web, and only the agents reach the home's SearXNG"):
    found = use("minerva", "web_search", query="how to descale a kettle")
    assert "Descale it with vinegar." in found and "https://kettles.example.net/descale" in found, found
    assert phone.succeed("cat /var/log/search").splitlines() == ["how to descale a kettle"]
    home.succeed(f"docker exec openclaw curl -sf -m 5 {SEARCH}/healthz")
    inside = home.succeed("docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' openclaw").strip()  # on docker's network
    home.fail(f"curl -sf -m 5 {SEARCH}/healthz", f"curl -sf -m 5 {SEARCH.replace('127.0.0.1', inside)}/healthz")
