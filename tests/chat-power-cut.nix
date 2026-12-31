# In encrypted chats, the power fails again and again while Mercury reads, thinks, writes and gets new keys. The owner's phone
# is another machine and stays on. It can read each answer afterwards, and nothing it sent is lost without a word.
agents:
{ pkgs, lib, ... }:
let
  shared = import ./agents-home.nix { inherit pkgs lib agents; };
  CUTS = 10;
in
{
  name = "chat-power-cut";
  globalTimeout = 3 * 3600; # each cut is a start and new keys for every agent
  nodes.home = {
    imports = [ shared.home ];
    # The home doesn't allow an encrypted room yet
    virtualisation.oci-containers.containers.synapse = {
      environment.PYTHONPATH = lib.mkForce "/allow";
      volumes = [ "${pkgs.writeTextDir "refuse_encryption.py" "class RefuseEncryption:\n    def __init__(self, config, api): pass\n"}:/allow:ro" ];
      ports = [ "8009:8008" ]; # for the phone
    };
  };
  nodes.phone.environment.systemPackages = [ (pkgs.callPackage ../chat/package.nix { phone = true; }) ];

  testScript = shared.script + ''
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

    def settled(sent: dict) -> str:
        """How the agent dealt with the owner's message: 'answered', 'asked' to send it again, or nothing so far."""
        [agent] = [agent for agent in AGENTS if ROOM[agent] == sent["room"]]
        return " and ".join(["answered"] * len(answers(agent, f"heard: {sent['body']}")) + ["asked"] * len(asks(agent, sent["event_id"])))

    def other_words() -> list[str]:
        """What the agents wrote that's neither, such as OpenClaw's own errors."""
        found = {m["event_id"]: m for m in heard("message") if m["sender"] in [f"@{agent}:example.org" for agent in AGENTS] and "body" in m}
        return [f"{m['sender']}: {m['body']}" for m in found.values() if "heard: " not in m["body"] and "end it again" not in m["body"]]

    def written() -> list[dict]:
        return [m for m in heard("message") if m["sender"] == "@ada:example.org" and "body" in m]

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

    home.wait_for_unit("agent-accounts.service", timeout=900)
    up("first start")
    phone.wait_for_unit("multi-user.target")
    owner = sign_in()
    ROOM = {agent: room(agent) for agent in AGENTS}
    for agent in AGENTS:
        call("PUT", f"rooms/{ROOM[agent]}/state/m.room.encryption", {"algorithm": "m.megolm.v1.aes-sha2"}, owner)
        assert call("GET", f"rooms/{ROOM[agent]}/state/m.room.encryption", None, owner)["algorithm"] == "m.megolm.v1.aes-sha2"
    call("POST", "logout", {}, owner)
    password = home.succeed("cat /var/lib/otium/matrix/ada").strip()
    phone.succeed(
        "touch /tmp/typed /tmp/heard",
        f"systemd-run --unit=element -E PHONE_PASSWORD={shlex.quote(password)} -E PATH=$PATH sh -c "
        "'tail -f -n +1 /tmp/typed | otium-chat-phone ada --homeserver http://home:8009 --store /var/lib/element > /tmp/heard'",
    )
    until(lambda: bool(heard("ready")), 120)

    with subtest("every agent answers in an encrypted chat"):
        for agent in AGENTS:
            ask(agent, f"hello {agent}")

    with subtest("a stop in the middle of a long answer leaves nobody deaf"):
        enter(f"{ROOM['mercury']} take 100 seconds")
        time.sleep(70)
        start = time.monotonic()
        home.succeed("systemctl stop docker-openclaw.service")
        clean = home.execute("test -e /var/lib/otium-chat/agents-stopped")[0] == 0
        print(f"MEASURED stop in a long answer: {time.monotonic() - start:.0f}s, clean: {clean}")
        home.succeed("systemctl start docker-openclaw.service")
        up("after that stop")
        ask("mercury", "and now")

    with subtest("a message nobody can read doesn't hold up the next one, not even after a restart"):
        broken = tell(f"--no-key {ROOM['mercury']} broken", "sent")["event_id"]
        ask("mercury", "right after it")
        home.succeed("systemctl restart docker-openclaw.service")
        up("with a message nobody can read")
        ask("mercury", "after the restart")

    with subtest("what the phone wrote in a plane, before the power cut, is answered and not asked for"):
        write_in_a_plane("from the plane")
        home.succeed("systemctl start agents-unread.service")
        assert how("from the plane") == "answered"

    with subtest("in the week after a power cut, a message nobody can read is asked for once"):
        week = tell(f"--no-key {ROOM['mercury']} lost in the week", "sent")["event_id"]
        home.succeed("systemctl start agents-unread.service")
        until(lambda: bool(asks("mercury", week)))

    with subtest("the power fails ${toString CUTS} times, and each time the phone reads the next answer"):
        print(f"MEASURED before the first cut: the agents also wrote {other_words()}")
        for cut in range(${toString CUTS}):
            words = f"take 20 seconds for {cut}"
            # In turn: Mercury has just got it, thinks, writes, gets new keys after the next start, or is off when the owner writes
            case = cut % 5
            # First only for a moment, so that the lock of OpenClaw's last run can still count. Then for longer than that
            gone = 0 if cut < ${toString (CUTS / 2)} else 100
            if case < 4:
                enter(f"{ROOM['mercury']} {words}")
                time.sleep([1, 6, 15, 1][case])
            if case == 3:
                home.crash()
                home.start()
                home.wait_until_succeeds("docker ps --format '{{.Names}}' | grep -x openclaw-setup", timeout=900)
                time.sleep(10)
            back = power_cut(f"cut {cut}", words if case == 4 else "", gone)
            waited = home.succeed("journalctl -b -u docker-openclaw.service -o cat | grep '^waited' || true").strip()
            assert "\n" not in waited, waited  # once for all agents
            for agent in AGENTS:
                ask(agent, f"still there {agent} {cut}")
            took = f"every agent has answered {time.monotonic() - back:.0f}s after it came back"
            print(f"MEASURED cut {cut}: the power was gone for {gone}s, {took}, {waited or 'no lock to wait for'}, '{words}' was {how(words)}")
            print(f"MEASURED cut {cut}: so far the agents also wrote {other_words()}")

    with subtest("a message from the plane is answered even if the agents restart before they can read it"):
        write_in_a_plane("from the second plane")
        time.sleep(5)
        home.succeed("systemctl restart docker-openclaw.service")
        up("with a message they can't read yet")
        home.succeed("systemctl start agents-unread.service")
        assert how("from the second plane") == "answered"

    with subtest("in the end each message was answered or asked for, once, and the phone can read everything an agent wrote"):
        time.sleep(180)  # OpenClaw tries what it couldn't read that often, so a late second answer would be here by now
        wrong = {m["body"]: settled(m) for m in written() if settled(m) not in ["answered", "asked"]}
        assert wrong == {}, wrong
        assert (len(asks("mercury", broken)), len(asks("mercury", week))) == (0, 1)  # one from before the power cuts, one from after
        lost = {m["event_id"] for m in heard("message") if m.get("undecryptable")} - {m["event_id"] for m in heard("message") if "body" in m}
        assert len(lost) == 2, lost  # the two without a key
  '';
}
