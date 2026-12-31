# What tests/agents.nix does as the owner: signs in, writes to the agents and reads what they and the model said. The test
# sets CURL, CLIENT, owner, chats and failed.
sent = 0

@contextmanager
def part(name: str) -> Generator[None]:
    """A subtest the later ones don't need: they still run after it fails, and the test fails at its end."""
    try:
        with subtest(name):
            yield
    except Exception:
        traceback.print_exc()
        failed.append(name)

def call(token: str, method: str, path: str, body: dict | None = None) -> dict:
    data = "" if body is None else f"--json {shlex.quote(json.dumps(body))}"
    return json.loads(phone.succeed(f"{CURL} -X {method} -H 'Authorization: Bearer {token}' {data} '{CLIENT}/{path}'"))

def login(user: str) -> str:
    secret = home.succeed(f"cat /var/lib/otium/matrix/{user}").strip()
    who = {"type": "m.login.password", "identifier": {"type": "m.id.user", "user": user}, "password": secret}
    return call("", "POST", "login", who)["access_token"]

def say(token: str, room: str, words: str) -> str:
    global sent
    sent += 1
    return call(token, "PUT", f"rooms/{quote(room)}/send/m.room.message/{sent}", {"msgtype": "m.text", "body": words})["event_id"]

def since(room: str, event: str) -> list[str]:
    """What the agent said after that message, with every edit's newest words."""
    said = []
    for message in call(owner, "GET", f"rooms/{quote(room)}/messages?dir=b&limit=50")["chunk"]:
        if message["event_id"] == event:
            break
        if message["type"] == "m.room.message" and message["sender"] != "@ada:example.org":
            content = message["content"]
            said.append(content.get("m.new_content", content).get("body", ""))
    return said

def pictures() -> dict[str, str]:
    """Every agent's picture, as the owner's app loads it."""
    urls = {agent: call(owner, "GET", f"profile/@{agent}:example.org").get("avatar_url", "") for agent in chats}
    assert len(set(urls.values())) == len(chats), urls
    for url in urls.values():
        media = f"https://matrix.example.org/_matrix/client/v1/media/download/{url.removeprefix('mxc://')}"
        kind = phone.succeed(f"{CURL} --fail -H 'Authorization: Bearer {owner}' -o /tmp/face -w '%{{content_type}}' {media} && head -c 4 /tmp/face | tail -c 3")
        assert kind == "image/pngPNG", (url, kind)
    return urls

def hears(room: str, event: str, words: str, seconds: int = 240) -> str:
    end = time.monotonic() + seconds
    said: list[str] = []
    while time.monotonic() < end:
        said = since(room, event)
        for message in said:
            if words in message:
                return message
        time.sleep(3)
    for r in requests()[-3:]:
        print(sorted(t["function"]["name"] for t in r["request"].get("tools", [])), json.dumps(r["request"]["messages"][-4:])[-4000:])
    print(home.succeed("docker logs --tail 80 openclaw 2>&1"))
    raise AssertionError(f"no {words!r} in {said}")

def ask(agent: str, words: str, answer: str = "heard:") -> str:
    return hears(chats[agent], say(owner, chats[agent], words), answer)

def use(agent: str, tool: str, **args: object) -> str:
    return ask(agent, f"call {tool} {json.dumps(args)}")

def provider() -> str:
    """All that the model got, a request per line."""
    phone.copy_from_machine("/var/log/provider")  # Reason: the console loses a piece of something this long now and then
    return (phone.out_dir / "provider").read_text()

def requests() -> list[dict]:
    return [json.loads(line) for line in provider().rpartition("\n")[0].split("\n")]  # the last line may still be on its way

def jobs() -> list[dict]:
    """What the home planned for the first days, by name."""
    listed = json.loads(home.succeed("docker exec openclaw node dist/index.js cron list --all --json"))["jobs"]
    return sorted((job for job in listed if job["name"].startswith("intro-")), key=lambda job: job["name"])

def texts(request: dict) -> list[tuple[str, str]]:
    """Every message's role and words."""
    said = []
    for message in request["request"]["messages"]:
        content = message["content"] or ""
        said.append((message["role"], content if isinstance(content, str) else "\n".join(part.get("text", "") for part in content)))
    return said

def told(request: dict) -> str:
    """The agent's instructions: the first ones, and what OpenClaw changed since."""
    return "\n".join(words for role, words in texts(request) if role == "system" or "\nSystem prompt update." in f"\n{words}")

def who(request: dict) -> str:
    """The id of the agent that asked."""
    # Reason: the redactor may take the word "session" for a name
    return re.findall(r"agent=(\w+) \| \w+=agent:", "\n".join(words for _, words in texts(request)))[-1]
