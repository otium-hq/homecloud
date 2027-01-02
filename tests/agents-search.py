# The part of tests/agents.nix about web search: the home's own SearXNG, with a made-up engine behind it on the phone. It comes
# after the browser's part, where OpenClaw crashes, so SearXNG has to have come back with it.
with part("an agent searches the web after OpenClaw crashed, and only the agents reach the home's SearXNG"):
    home.wait_until_succeeds(f"docker exec openclaw curl -sf -m 5 {SEARCH}/healthz", timeout=120)
    found = use("minerva", "web_search", query="how to descale a kettle")
    assert "Descale it with vinegar." in found and "https://kettles.example.net/descale" in found, found
    assert phone.succeed("cat /var/log/search").splitlines() == ["how to descale a kettle"]
    inside = home.succeed("docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' openclaw").strip()  # on docker's network
    home.fail(f"curl -sf -m 5 {SEARCH}/healthz", f"curl -sf -m 5 {SEARCH.replace('127.0.0.1', inside)}/healthz")
