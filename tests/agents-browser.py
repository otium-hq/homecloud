# The part of tests/agents.nix about Mercury's browser.
with part("Mercury signs in to a website in his browser, and still is after the power went out"):
    shown = use("mercury", "browser", action="open", targetUrl=SHOP, label="shop")
    assert "Who are you?" in use("mercury", "browser", action="snapshot", targetId="shop"), shown
    use("mercury", "browser", action="act", kind="type", targetId="shop", selector="input", text="ada", submit=True)
    assert "Welcome back, ada" in use("mercury", "browser", action="snapshot", targetId="shop")
    # He hears that nobody would see OpenClaw's card for a login, and his browser goes on working
    refused = use("mercury", "browser", action="requestLogin", target="host", targetId="shop")
    assert "The owner can't see this card" in refused, refused
    assert "Welcome back, ada" in use("mercury", "browser", action="snapshot", targetId="shop")
    # No code of his own in a page: not on offer, and not when he tries
    offered = json.dumps(next(tool for tool in requests()[-1]["request"]["tools"] if tool["function"]["name"] == "browser"))
    assert '"snapshot"' in offered and '"evaluate"' not in offered, offered
    ran = use("mercury", "browser", action="act", kind="evaluate", targetId="shop", fn="() => 1000 + 42")
    assert "1042" not in ran, ran
    home.wait_until_succeeds(f"grep -aq '{SHOP_HOST}' /var/lib/openclaw/state/browser/openclaw/user-data/Default/Cookies", timeout=60)
    # Reason: Chrome's lock stays, with the name of a container that's gone
    home.succeed("docker kill openclaw")
    home.succeed("test -L /var/lib/openclaw/state/browser/openclaw/user-data/SingletonLock")
    home.wait_until_fails(READY, timeout=60)
    home.wait_until_succeeds(READY, timeout=600)
    use("mercury", "browser", action="open", targetUrl=SHOP, label="again")
    assert "Welcome back, ada" in use("mercury", "browser", action="snapshot", targetId="again")

with part("Mercury's browser can't open the home's own pages"):
    for url in ["https://openclaw.example.org/", *INSIDE]:
        answer = use("mercury", "browser", action="open", targetUrl=url).lower()
        assert "block" in answer or "not allowed" in answer or "denied" in answer, (url, answer)
