# The power fails while the agents run. Afterwards each has a device it can trust, signed with its own keys, and answers
# again, with nobody's help. What came in while it was off, it asks for once more. After a clean stop they go on with the
# device they had, and ask only for what they were answering. One that can't get a device stays out, and the others chat.
agents:
{ pkgs, lib, ... }:
let
  shared = import ./agents-home.nix { inherit pkgs lib agents; };
  # It writes all through the agents' start: to Mercury the whole time, to Minerva twice before. Atlas (who gets a second one soon
  # after) and Vulcan get theirs right when their chat starts, between what OpenClaw calls history and what it answers
  phone = pkgs.writeShellApplication {
    name = "phone";
    runtimeInputs = [ pkgs.coreutils pkgs.curl pkgs.gnugrep pkgs.jq pkgs.systemd ];
    text = ''
      send() { # agent, words
        curl -sS --fail -X PUT -H "Authorization: Bearer $TOKEN" --json "{\"msgtype\":\"m.text\",\"body\":\"$1-$2.\"}" \
          "$MATRIX/rooms/$(cat "/var/lib/otium/matrix/$1.room")/send/m.room.message/$2" | jq -r ".event_id + \" $1-$2.\"" >> "/tmp/sent-$1"
      }
      for words in one two; do send minerva "while-off-$words"; done
      journalctl -f -n 0 -o cat -u docker-openclaw.service | grep --line-buffered -oP '\[\K(atlas|vulcan)(?=\] starting provider)' |
        while read -r agent; do
          [[ ! -e /tmp/sent-$agent ]] || continue
          send "$agent" just-now
          [[ $agent != atlas ]] || (sleep 8; send atlas right-after) &
        done &
      for n in $(seq 1000); do send mercury "during-$n"; sleep 6; done # any faster and Synapse slows it down
    '';
  };
in
{
  name = "agent-keys";
  nodes.home.imports = [ shared.home { systemd.services.encrypted-chats.enable = false; } ]; # the owner here is curl, which can't read them

  testScript = shared.script + ''
    def devices() -> dict[str, str]:
        """Each agent's device, once it's signed with that agent's own keys and is the only one beside the home's."""
        found = {}
        for agent in AGENTS:
            user = f"@{agent}:example.org"
            found[agent] = json.loads(home.succeed(f"cat /var/lib/otium-chat/{agent}/openclaw-device.json"))["deviceId"]
            keys = call("POST", "keys/query", {"device_keys": {user: []}}, owner)
            [signer] = keys["self_signing_keys"][user]["keys"]
            assert len(keys["device_keys"][user]) == 2, keys["device_keys"][user].keys()
            assert signer in keys["device_keys"][user][found[agent]]["signatures"][user], (agent, keys)
        return found

    def write(agent: str, words: str) -> str:
        return call("PUT", f"rooms/{room(agent)}/send/m.room.message/{time.monotonic_ns()}", {"msgtype": "m.text", "body": words}, owner)["event_id"]

    def said(login: str) -> list[dict]:
        """What this account wrote in its chat with the owner, newest first."""
        chunk = call("GET", f"rooms/{room(login)}/messages?dir=b&limit=500", None, owner)["chunk"]
        return [e["content"] for e in chunk if e["sender"] == f"@{login}:example.org" and e["type"] == "m.room.message"]

    def ask(agent: str, words: str) -> None:
        write(agent, words)
        retry(lambda _last_try: any(f"heard: {words}" in json.dumps(content) for content in said(agent)), timeout_seconds=180)

    def taken(agent: str) -> list[str]:
        """The messages OpenClaw has taken since it started (taken-plugin). Before the first one there's no file."""
        return [line.split()[1] for line in home.succeed(f"grep -xE '{agent} [^ ]+' /var/lib/openclaw/state/otium-taken || true").splitlines()]

    def settled(agent: str, wrote: dict[str, str]) -> list[str]:
        """These messages, oldest first, by ID: each one reached the model, or the agent asked for it. Returns what OpenClaw took."""
        home.wait_until_succeeds("systemctl show -P SubState agents-back.service | grep -x dead", timeout=120)
        noted = [event for event in wrote if event in taken(agent)]
        left = [event for event in wrote if event not in noted]
        asked = [c for c in said(agent) if "I was off" in c["body"] and c["m.relates_to"]["m.in_reply_to"]["event_id"] in wrote]
        print(f"MEASURED {agent}: OpenClaw took {[wrote[e] for e in noted]}, asked again for {[wrote[c['m.relates_to']['m.in_reply_to']['event_id']] for c in asked]}")
        assert left == list(wrote)[:len(left)], (agent, "a gap", left)
        assert [c["m.relates_to"]["m.in_reply_to"]["event_id"] for c in asked] == left[:1], (agent, asked, left)
        assert all(("what came right after it" in c["body"]) == (len(left) > 1) for c in asked), (agent, asked, left)
        for event in noted:  # several can end up in one answer, so only the model's requests show each
            home.wait_until_succeeds(f"grep -qF {shlex.quote(wrote[event])} /var/log/provider", timeout=120)
        return noted

    def at_model(words: str, agent: str) -> None:
        """Waits until the model works on this for the agent (by its id)."""
        # Reason: after a power cut the file can have zero bytes in it, and without -a grep then prints no line
        home.wait_until_succeeds(f"grep -aF {shlex.quote(words)} /var/log/provider | grep -qF agent={agent}", timeout=120)

    def hand_over(name: str) -> None:
        """Mercury has Vulcan do something, and waits for him. His own model can't read how long it takes."""
        time.sleep(5)  # OpenClaw starts no helper in the turn that passes on the last one's result
        write("mercury", f'call sessions_spawn {{"agentId": "engineer", "task": "take \\u0034\\u0030 seconds for {name}"}} call sessions_yield {{"message": "Vulcan is on it."}}')
        at_model(f"take 40 seconds for {name}", "engineer")

    def came(agent: str, words: str) -> bool:
        """Once the agent has said this. Fails when it comes twice, or the agent also asks to send it again."""
        chat = [content["body"] for content in said(agent)]
        assert sum(words in body for body in chat) < 2, (words, chat)
        assert not any("I was off" in body or "gateway restart" in body for body in chat), chat
        return any(words in body for body in chat)

    def power_cut() -> None:
        home.crash()
        home.start()
        home.wait_for_unit("agent-accounts.service", timeout=900)

    home.wait_for_unit("agent-accounts.service", timeout=900)
    owner = sign_in()
    up("first start")

    with subtest("every agent has a device of its own from the start, and answers"):
        first = devices()
        for agent in AGENTS:
            ask(agent, f"hello {agent}")

    with subtest("after a clean stop they keep it"):
        home.succeed("systemctl stop docker-openclaw.service", "systemctl start docker-openclaw.service")
        up("clean stop")
        assert devices() == first
        ask("mercury", "back so soon")

    with subtest("a run that ends without a word is no clean stop, not even right after one"):
        home.succeed("systemctl restart docker-openclaw.service")
        home.wait_until_succeeds("docker kill -s TERM openclaw", timeout=60)  # OpenClaw doesn't listen for it yet
        up("no word")
        kept = devices()
        assert not set(kept.values()) & set(first.values()), (first, kept)

    with subtest("and go on with what they were at, and Mercury gets what he waits for from Vulcan"):
        hand_over("the stop")
        write("atlas", "take 60 seconds over that.")
        at_model("take 60 seconds over that.", "body")
        home.succeed("systemctl restart docker-openclaw.service")
        up("in the middle of an answer")
        retry(lambda _last_try: came("atlas", "heard: take 60 seconds over that."), timeout_seconds=300)
        retry(lambda _last_try: came("mercury", "for the stop"), timeout_seconds=300)

    with subtest("Mercury also gets it when the power fails while Vulcan is at it, or while he passes it on"):
        for name in ["the first cut", "the second cut"]:
            hand_over(name)
            if name == "the second cut":  # the task comes back with its result
                at_model(f"<prompt-data>\\ntake 40 seconds for {name}", "assistant")
            time.sleep(10)
            power_cut()
            up(name)
            first, kept = kept, devices()  # the first cut comes after a clean stop and a start
            assert not set(kept.values()) & set(first.values()), (first, kept)
            retry(lambda _last_try: came("mercury", f"for {name}"), timeout_seconds=300)
        home.wait_until_succeeds("systemctl show -P SubState agents-back.service | grep -x dead", timeout=120)
        assert came("mercury", "for the stop") and came("atlas", "heard: take 60 seconds over that.")

    with subtest("what an agent has just done when the power fails, it doesn't do again, and it still knows of it"):
        busy = "take 30 seconds before it."
        _, ahead = write("minerva", busy), write("atlas", busy)
        # Atlas makes a file, and then the model takes a minute for the answer, since the tool names the file
        tool = 'call write {"path": "take \\u0036\\u0030 seconds over it.txt", "content": "once"}'
        answer, begun = write("minerva", "only once."), write("atlas", tool)
        retry(lambda _last_try: answer in taken("minerva") and begun in taken("atlas"), timeout_seconds=20)
        # Reason: both wait on disk now. From here on only what somebody flushes gets there
        home.succeed("sysctl -w vm.dirty_writeback_centisecs=0 vm.dirty_expire_centisecs=360000", "sync")
        retry(lambda _last_try: came("minerva", "heard: only once."), timeout_seconds=120)
        at_model("take 60 seconds over it.txt", "body")
        power_cut()
        up("right after it")
        assert settled("atlas", {ahead: busy, begun: tool}) == []  # it asks for both
        home.succeed(": > /var/log/provider")
        ask("atlas", "after it")
        ask("minerva", "after it")
        assert came("minerva", "heard: only once.")
        assert home.succeed("grep -a agent=body /var/log/provider | head -n 1").count('"tool_calls":') == 1  # it knows of the first one

    ${builtins.readFile ./agent-keys-reminder.py}
    with subtest("after a power cut each gets a new one, asks once for what it missed, and answers"):
        power_cut()
        home.succeed(f"systemd-run --unit=phone -E TOKEN={owner} -E MATRIX={MATRIX} ${lib.getExe phone}")
        up("power cut")
        home.succeed("sleep 20", "systemctl stop phone.service")
        second = devices()
        assert not set(second.values()) & set(kept.values()), (kept, second)
        for agent in AGENTS:
            ask(agent, f"still there {agent}")
        home.fail("journalctl -b -u docker-openclaw.service | grep 'refusing another owner'")
        for agent in AGENTS:
            noted = settled(agent, dict(line.split() for line in home.succeed(f"cat /tmp/sent-{agent}").splitlines()))
            # OpenClaw never takes what came while it was off, and takes what came once it ran. Vulcan's one is right between
            assert agent == "vulcan" or bool(noted) == (agent != "minerva"), (agent, noted)

    with subtest("one that can't get a device stays out, the others chat, and the owner hears about it"):
        password, state = "/var/lib/otium/matrix/vulcan", "/var/lib/openclaw/state/matrix/accounts/vulcan"
        # Minerva is cut off in the middle of an answer, with two more messages behind it
        waiting = {write("minerva", words): words for words in ["take 60 seconds over this.", "behind-one.", "behind-two."]}
        retry(lambda _last_try: set(waiting) <= set(taken("minerva")), timeout_seconds=30)
        home.succeed("systemctl kill -s KILL docker-openclaw.service; docker kill openclaw || true", f"mv {password} {password}.away && mkdir {password}",
                     f"rm -r {state}")  # so what's there afterwards OpenClaw has made itself
        home.succeed(": > /var/log/provider")
        up("without Vulcan")
        settled("minerva", waiting)
        home.succeed("test -e /var/lib/otium-chat/begun")  # Vulcan asks for its own once it's back
        ask("minerva", "who is there")
        retry(lambda _last_try: any("Vulcan can't chat right now" in content["body"] for content in said("otium")), timeout_seconds=120)
        home.fail(f"test -e {state}")

    with subtest("and it's back after the next start"):
        home.succeed(f"rmdir {password} && mv {password}.away {password}", "systemctl restart docker-openclaw.service")
        up("with Vulcan again")
        ask("vulcan", "welcome back")
  '';
}
