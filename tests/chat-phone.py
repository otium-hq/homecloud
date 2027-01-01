# The owner's phone in chat-power-cut.nix, and what it and the agents wrote. Comes after agents-home.nix's script.
from collections.abc import Callable

def heard(kind: str) -> list[dict]:
    """What the phone printed of this kind, oldest first."""
    lines = [json.loads(line) for line in phone.succeed("cat /tmp/heard").splitlines()]
    return [line for line in lines if line["kind"] == kind]

def until(done: Callable[[], bool], timeout: int = 600) -> None:
    def check(_last_try: bool) -> bool:
        # Element keeps such a message until the owner taps on it, so it wouldn't go out by itself
        stuck = [line for line in heard("send-error") if not line["recoverable"]]
        assert not stuck, stuck
        return done()
    retry(check, timeout_seconds=timeout)

def enter(line: str) -> None:
    phone.succeed(f"echo {shlex.quote(line)} >> /tmp/typed")

def tell(line: str, kind: str) -> dict:
    """Enters a line, and waits for what the phone prints about it."""
    before = len(heard(kind))
    enter(line)
    until(lambda: len(heard(kind)) > before, 60)
    return heard(kind)[-1]

def answers(agent: str, words: str) -> list[dict]:
    """What the phone can read of this agent's messages with these words in them."""
    found = [m for m in heard("message") if m["sender"] == f"@{agent}:example.org" and words in m.get("body", "")]
    return list({m["event_id"]: m for m in found}.values())

def asks(agent: str, event: str) -> list[dict]:
    return [m for m in answers(agent, "end it again") if m["in_reply_to"] == event]

def ask(agent: str, words: str) -> None:
    start = time.monotonic()
    enter(f"{ROOM[agent]} {words}")
    until(lambda: bool(answers(agent, f"heard: {words}")))
    print(f"MEASURED {agent}: '{words}' after {time.monotonic() - start:.0f}s")

def answer_to(body: str) -> str:
    """What only the answer to these words of the owner's has in it. For long_work that's what the file says."""
    return body.split('"content": "')[1].split('"')[0] if "call write" in body else f"heard: {body}"

def settled(sent: dict) -> str:
    """How the agent dealt with the owner's message: 'answered', 'asked' to send it again, or nothing so far."""
    [agent] = [agent for agent in AGENTS if ROOM[agent] == sent["room"]]
    return " and ".join(["answered"] * len(answers(agent, answer_to(sent["body"]))) + ["asked"] * len(asks(agent, sent["event_id"])))

def other_words() -> list[str]:
    """What the agents wrote that's neither, such as OpenClaw's own errors."""
    found = {m["event_id"]: m for m in heard("message") if m["sender"] in [f"@{agent}:example.org" for agent in AGENTS] and "body" in m}
    return [f"{m['sender']}: {m['body']}" for m in found.values() if "heard: " not in m["body"] and "end it again" not in m["body"]]

def long_work(why: str) -> str:
    """Words that keep an agent busy for 400 seconds, with two tools."""
    return 'call write {"path": "work.txt", "content": "take 200 seconds %s"} call read {"path": "work.txt"} but first say on it' % why

def written() -> list[dict]:
    return [m for m in heard("message") if m["sender"] == "@ada:example.org" and "body" in m]

def not_once() -> dict[str, str]:
    """The owner's messages that weren't answered or asked for exactly once, so far."""
    return {m["body"]: settled(m) for m in written() if settled(m) not in ["answered", "asked"]}

def by_itself() -> list[str]:
    """What an agent wrote that answers none of them, such as that it goes on."""
    bodies = [*(answer_to(m["body"]) for m in written()), "pelican"]  # that's from the file
    found = [m["body"] for m in heard("message") if "heard: " in m.get("body", "") and not any(body in m["body"] for body in bodies)]
    return found + [words for words in other_words() if "gateway restart" in words]

def unreadable() -> set[str]:
    return {m["event_id"] for m in heard("message") if m.get("undecryptable")} - {m["event_id"] for m in heard("message") if "body" in m}

def how(words: str) -> str:
    """Waits until this message is settled, and says how."""
    until(lambda: any(settled(m) for m in written() if m["body"] == words))
    [result] = {settled(m) for m in written() if m["body"] == words}
    print(f"MEASURED '{words}' was {result}")
    return result

def power_cut(what: str, meanwhile: str = "", gone: int = 0) -> float:
    """Gives the time at which the power came back."""
    home.crash()
    if meanwhile:
        enter(f"{ROOM['mercury']} {meanwhile}")
    time.sleep(gone)
    back = time.monotonic()
    home.start()
    home.wait_for_unit("agent-accounts.service", timeout=900)
    up(what)
    return back

def write_in_a_plane(words: str) -> None:
    """The phone is offline over a power cut. What it wrote goes out for the devices from before, so only the home gets the key."""
    tell("!shut", "shut")
    enter(f"{ROOM['mercury']} {words}")
    power_cut(words)
    tell("!open 3000", "syncing")
