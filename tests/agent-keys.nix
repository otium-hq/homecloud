# The power fails while the agents run. Afterwards each has a device it can trust, signed with its own keys, and answers
# again, with nobody's help. What came in while it was off, it asks for once more. After a clean stop they go on with the
# device they had. One that can't get a device stays out, and the others chat.
agents:
{ pkgs, lib, ... }:
let
  shared = import ./agents-home.nix { inherit pkgs lib agents; };
  # It writes all through the agents' start: to Mercury the whole time, and to Minerva twice before. Atlas and Vulcan get theirs
  # right when their chat starts, which is the moment between what OpenClaw calls history and what it answers. Atlas gets a
  # second one soon after
  phone = pkgs.writeShellApplication {
    name = "phone";
    runtimeInputs = [ pkgs.coreutils pkgs.curl pkgs.gnugrep pkgs.jq pkgs.systemd ];
    text = ''
      send() { # agent, words
        curl -sS --fail -X PUT -H "Authorization: Bearer $TOKEN" --json "{\"msgtype\":\"m.text\",\"body\":\"$2\"}" \
          "$MATRIX/rooms/$(cat "/var/lib/otium/matrix/$1.room")/send/m.room.message/$2" | jq -r .event_id >> "/tmp/sent-$1"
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
  nodes.home = shared.home;

  testScript = shared.script + ''
    sent = 0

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
        global sent
        sent += 1
        return call("PUT", f"rooms/{room(agent)}/send/m.room.message/{sent}", {"msgtype": "m.text", "body": words}, owner)["event_id"]

    def said(login: str) -> list[dict]:
        """What this account wrote in its chat with the owner, newest first."""
        chunk = call("GET", f"rooms/{room(login)}/messages?dir=b&limit=500", None, owner)["chunk"]
        return [e["content"] for e in chunk if e["sender"] == f"@{login}:example.org" and e["type"] == "m.room.message"]

    def ask(agent: str, words: str) -> None:
        write(agent, words)
        retry(lambda _last_try: any(f"heard: {words}" in json.dumps(content) for content in said(agent)), timeout_seconds=180)

    home.wait_for_unit("agent-accounts.service", timeout=900)
    owner = sign_in()
    up("first start")

    with subtest("every agent has a device of its own from the start, and answers"):
        first = devices()
        for agent in AGENTS:
            ask(agent, f"hello {agent}")

    with subtest("after a clean stop they keep it"):
        home.succeed("systemctl restart docker-openclaw.service")
        up("clean stop")
        assert devices() == first
        ask("mercury", "back so soon")

    with subtest("after a power cut each gets a new one, asks once for what it missed, and answers"):
        home.crash()
        home.start()
        home.wait_for_unit("agent-accounts.service", timeout=900)
        home.succeed(f"systemd-run --unit=phone -E TOKEN={owner} -E MATRIX={MATRIX} ${lib.getExe phone}")
        up("power cut")
        home.succeed("sleep 20", "systemctl stop phone.service")
        second = devices()
        assert not set(second.values()) & set(first.values()), (first, second)
        for agent in AGENTS:
            ask(agent, f"still there {agent}")
        home.fail("journalctl -b -u docker-openclaw.service | grep 'refusing another owner'")
        for agent in AGENTS:
            home.wait_until_succeeds(f"test ! -e /var/lib/otium-chat/{agent}/off-since", timeout=120)
            wrote = home.succeed(f"cat /tmp/sent-{agent}").split()
            asked = [c["m.relates_to"]["m.in_reply_to"]["event_id"] for c in said(agent) if "I was off" in c["body"]]
            answered = [c["body"] for c in said(agent) if any(words in c["body"] for words in ["just-now", "right-after", "during-", "while-off-"])]
            several = [c["body"] for c in said(agent) if "what came right after it" in c["body"]]
            print(f"MEASURED {agent}: {len(wrote)} messages, answered {answered}, asked again for {asked}")
            if agent == "mercury":
                assert asked == wrote[:1] and several and answered, (asked, answered, wrote)
            elif agent == "minerva":
                assert asked == wrote[:1] and several and not answered, (asked, answered, wrote)
            else:  # the first is answered or asked for, and never both, whatever came after it
                assert (asked == wrote[:1]) != any("just-now" in body for body in answered), (agent, asked, answered, wrote)
                assert agent != "atlas" or any("right-after" in body for body in answered), (asked, answered)

    with subtest("one that can't get a device stays out, the others chat, and the owner hears about it"):
        password, state = "/var/lib/otium/matrix/vulcan", "/var/lib/openclaw/state/matrix/accounts/vulcan"
        home.succeed("systemctl kill -s KILL docker-openclaw.service; docker kill openclaw || true", f"mv {password} {password}.away && mkdir {password}",
                     f"rm -r {state}")  # so what's there afterwards OpenClaw has made itself
        up("without Vulcan")
        ask("minerva", "who is there")
        retry(lambda _last_try: any("Vulcan can't chat right now" in content["body"] for content in said("otium")), timeout_seconds=120)
        home.fail(f"test -e {state}")

    with subtest("and it's back after the next start"):
        home.succeed(f"rmdir {password} && mv {password}.away {password}", "systemctl restart docker-openclaw.service")
        up("with Vulcan again")
        ask("vulcan", "welcome back")
  '';
}
