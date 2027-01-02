# The owner writes to the agents in their chat app. They answer, hand work to each other, remind on time, and can't reach
# the home's secrets or its network. The model sees no real name, strangers get nothing, and an update brings the agents'
# new words without touching what the owner made theirs.
agents:
{ pkgs, lib, ... }:
let
  cfg = import ../cfg.nix;
  lan = import ./lan.nix { inherit pkgs; sites = [ "matrix" "ntfy" "openclaw" ]; };
  words = pkgs.callPackage ./agents-words.nix { inherit agents; };
  trustCa = "${pkgs.curl}/bin/curl -sk --retry 60 --retry-all-errors --retry-delay 1 -o /var/lib/test-ca.pem https://acme.test:15000/roots/0";
in
{
  name = "agents";
  nodes = lan.nodes // {
    # The phone also plays the model
    phone = {
      imports = [ lan.nodes.phone ./mailbox.nix ./search-engine.nix ];
      networking.firewall.allowedTCPPorts = [ 9000 9002 ];
      systemd.services.provider = {
        serviceConfig.ExecStart = "${pkgs.nodejs}/bin/node ${./fake-provider.mjs}"; # started below
      };
      systemd.services.shop = { wantedBy = [ "multi-user.target" ]; serviceConfig.ExecStart = "${pkgs.nodejs}/bin/node ${./shop.mjs}"; };
    };
    home = { nodes, ... }: {
      imports = [ lan.nodes.home ../server/agents.nix ../server/sign-out.nix ./mailbox-known.nix ./search-engine-known.nix ];
      otium.workspaces = lib.mkDefault words.now;
      otium.openclaw.settings.browser.ssrfPolicy.allowedHostnames = [ nodes.phone.networking.primaryIPAddress ]; # the only website there is
      otium.offers = [ "intro-backup" "intro-tea" ];
      otium.model = { url = "http://${nodes.phone.networking.primaryIPAddress}:9000/v1"; name = "test-model"; contextTokens = 131072; };
      # An update, and a home that gets its own model
      specialisation.update.configuration.otium = { workspaces = words.next; model.inHome = true; };
      # Reason: this small drive would get a warning, one message more than the test counts on
      systemd.timers.backup-watch.enable = false;
      system.switch.enable = true;
      virtualisation = { memorySize = 9216; cores = 8; diskSize = 40960; };
      # The containers must trust the test's certificates, as they trust Let's Encrypt's in a real home
      virtualisation.oci-containers.containers = {
        synapse = { volumes = [ "/var/lib/test-ca.pem:/test-ca.pem:ro" ]; environment.SSL_CERT_FILE = "/test-ca.pem"; };
        openclaw = { volumes = [ "/var/lib/test-ca.pem:/test-ca.pem:ro" ]; environment.NODE_EXTRA_CA_CERTS = "/test-ca.pem"; };
      };
      systemd.services.docker-synapse.serviceConfig.ExecStartPre = lib.mkBefore [ trustCa ];
      systemd.services.docker-openclaw.serviceConfig.ExecStartPre = lib.mkBefore [ trustCa ];
    };
  };

  testScript = { nodes, ... }: ''
    import json
    import re
    import shlex
    import time
    import traceback
    from collections.abc import Generator
    from contextlib import contextmanager
    from urllib.parse import quote

    CURL = "curl -sS --cacert /tmp/ca.pem"
    CLIENT = "https://matrix.example.org/_matrix/client/v3"
    ACCOUNT = "DOMAIN=example.org ${pkgs.callPackage ../server/matrix-account.nix { }}/bin/otium-matrix-account"
    READY = "curl -sf http://127.0.0.1:${toString cfg.openclaw.port}/readyz"
    MERCURY = "/var/lib/openclaw/state/workspace-assistant"
    INTRO = [job for job in json.load(open("${words.now}/bootstrap/intro.json"))["jobs"] if job["name"] in ["intro-backup", "intro-tea"]]
    INTERVIEW = ["The owner speaks Spanish", "You've already sent the owner this", "soy Mercury. Tu casa está lista", "- Language: Spanish"]
    WGER = "http://127.0.0.1:${toString cfg.wger.port}/api/v2"
    SHOP_HOST = "${nodes.phone.networking.primaryIPAddress}"
    SHOP = f"http://{SHOP_HOST}:9002/"
    SEARCH = "http://127.0.0.1:${toString cfg.searxng.port}"
    INSIDE = ["http://172.17.0.1:${toString cfg.modelRouter.port}/healthz", "http://127.0.0.1:${toString cfg.openclaw.port}/"]
    failed: list[str] = []

    ${builtins.readFile ./agents-chat.py}
    start_all()
    ${lan.ca}
    home.wait_for_unit("agent-accounts.service", timeout=900)
    home.wait_until_succeeds(READY, timeout=600)

    with subtest("a chat with each agent that can do its job waits for the owner, with nothing to accept"):
        home.succeed("mkdir -p /var/lib/signup && echo es > /var/lib/signup/language")  # as after a Spanish phone's sign-up
        # Reason: a command that opens Mercury's chat connection leaves it no right to use its tools, so the greeting must do without OpenClaw
        home.succeed("systemctl stop docker-openclaw.service")
        owner = login("ada")
        direct = call(owner, "GET", "user/@ada:example.org/account_data/m.direct")
        chats = {agent: direct[f"@{agent}:example.org"][0] for agent in ["mercury", "minerva", "atlas", "vulcan"]}
        every_chat = sorted([*chats.values(), direct["@otium:example.org"][0]])  # and "Your home"
        assert every_chat == sorted(call(owner, "GET", "joined_rooms")["joined_rooms"]), direct
        faces = pictures()  # before Mercury's hello: Element keeps the picture a message was sent with
        home.succeed("systemctl restart agent-accounts.service")
        home.fail("systemctl is-active docker-openclaw.service")
        assert pictures() == faces
        home.succeed("echo old > /tmp/old.png", f"{ACCOUNT} picture minerva /tmp/old.png", "systemctl restart agent-accounts.service")
        assert pictures()["minerva"] != faces["minerva"]  # a later release's picture replaces the one that's there

    with part("Mercury speaks first, once, in the owner's language, and before the model works"):
        hears(chats["mercury"], "", "¿te llamo Ada?", 120)
        home.succeed("systemctl start docker-openclaw.service")
        home.wait_until_succeeds("test -e /var/lib/otium/matrix/mercury.hello", timeout=300)
        assert len(since(chats["mercury"], "")) == 1, since(chats["mercury"], "")
        planned = jobs()
        phone.succeed("systemctl start provider")

    ${builtins.readFile ./agents-intro.py}
    with part("Mercury answers"):
        ask("mercury", "hello there", "hello there")
        assert all(words in told(requests()[-1]) for words in INTERVIEW), told(requests()[-1])
        assert home.succeed(f"cat {MERCURY}/USER.md").count("Ada Lovelace") == 1

    with part("the model sees no real name or number, and the owner reads them as they are"):
        real = ask("mercury", "My neighbour Beatrice Kowalczyk is on +1 312 555 0147, call her Bea. Her letter is scan_lovelace_2027.pdf.", "neighbour")
        assert "Kowalczyk" in real and "312 555 0147" in real and "scan_lovelace_2027" in real, real
        seen = provider()
        assert not [word for word in ["kowalczyk", "555 0147", "lovelace"] if word in seen.lower()]  # Lovelace: the owner, in a file's name too
        assert "Henryk Wisniewski is a name in our own words." in seen

    ${builtins.readFile ./agents-waiting.py}
    with part("a stranger gets nothing"):
        home.succeed(f"{ACCOUNT} create eve Eve")
        eve = login("eve")
        room = call(eve, "POST", "createRoom", {"invite": ["@mercury:example.org"], "preset": "private_chat", "is_direct": True})["room_id"]
        say(eve, room, "words-from-eve")
        time.sleep(20)
        say(eve, room, "words-from-eve")
        ask("mercury", "still there", "still there")
        assert "words-from-eve" not in provider()
        senders = {m["sender"] for m in call(eve, "GET", f"rooms/{quote(room)}/messages?dir=b&limit=50")["chunk"] if m["type"] == "m.room.message"}
        assert senders == {"@eve:example.org"}, senders

    with part("Vulcan can ask about the backup, and nobody else"):
        assert "no backup is set up" in use("vulcan", "home_backup", action="status")
        for agent in ["minerva", "atlas"]:
            ask(agent, f"it is {agent}", agent)

    with part("Mercury hands work to Vulcan and brings the answer"):
        task = 'call home_backup {"action": "status"}'
        event = say(owner, chats["mercury"], "call sessions_spawn " + json.dumps({"agentId": "engineer", "task": task}))
        hears(chats["mercury"], event, "no backup is set up")

    with part("Mercury hands work to Atlas and brings the answer"):
        event = say(owner, chats["mercury"], "call sessions_spawn " + json.dumps({"agentId": "body", "task": "a hard question about sleep"}))
        hears(chats["mercury"], event, "a hard question about sleep")

    with part("Mercury ends the interview without a shell"):
        ask("mercury", "one more question", "one more question")
        assert "BOOTSTRAP.md\n(removed)" not in told(requests()[-1])
        use("mercury", "apply_patch", input="*** Begin Patch\n*** Delete File: BOOTSTRAP.md\n*** End Patch")
        home.fail(f"test -e {MERCURY}/BOOTSTRAP.md")
        ask("mercury", "all done", "all done")
        assert "BOOTSTRAP.md\n(removed)" in told(requests()[-1]), told(requests()[-1])

    with part("an update brings new words and leaves the owner's alone"):
        theirs = {"USER.md": "- Likes tea", "MEMORY.md": "- Bins go out on Monday", "IDENTITY.md": "- Name: Jeeves", "skills/tea/SKILL.md": "---\nname: tea\ndescription: How the owner takes tea\n---"}
        for file, words in theirs.items():
            home.succeed(f"cd {MERCURY} && mkdir -p $(dirname {file}) && echo '{words}' > {file} && chown -R 1000:1000 $(dirname {file})")
        home.succeed("/run/current-system/specialisation/update/bin/switch-to-configuration test")
        home.wait_until_succeeds(READY, timeout=600)
        ask("mercury", "good morning", "good morning")
        words_now = told(requests()[-1])
        for new in ["A rule from the new release.", "A skill from the new release", "How the owner takes tea"]:
            assert new in words_now, words_now
        assert "Name: Jeeves" in words_now and "interview of the new release" not in words_now, words_now
        for file, words in theirs.items():
            assert home.succeed(f"cat {MERCURY}/{file}").strip() == words
        assert every_chat == sorted(call(owner, "GET", "joined_rooms")["joined_rooms"])

    with part("a model in the home sees names as they are"):
        ask("mercury", "And Beatrice Kowalczyk came by.", "Kowalczyk")
        assert "Beatrice Kowalczyk came by" in phone.succeed("tail -n 1 /var/log/provider")
        assert home.succeed("cat ${agents}/workspaces/assistant/AGENTS.md").strip() in told(requests()[-1]), told(requests()[-1])

    ${builtins.readFile ./agents-wger.py}
    with part("no agent can read the home's secrets"):
        token = home.succeed("cat /var/lib/openclaw/token").strip()
        for path in ["/home/node/.openclaw/secrets.json", "../secrets.json"]:
            answer = use("vulcan", "read", path=path)
            assert token not in answer and "example.org" not in answer, answer
        assert token not in provider()

    with part("no agent can open the home's own pages"):
        for url in ["https://openclaw.example.org/readyz", "http://172.17.0.1:${toString cfg.modelRouter.port}/healthz", "http://${nodes.home.networking.primaryIPAddress}/"]:
            answer = use("mercury", "web_fetch", url=url).lower()
            assert "block" in answer, answer

    ${builtins.readFile ./agents-search.py}
    ${builtins.readFile ./agents-browser.py}
    ${builtins.replaceStrings [ "MAIL_SEND" ] [ "${./mail-send.py}" ] (builtins.readFile ./agents-mail.py)}
    ${builtins.readFile ./agents-reminder.py}
    with part("every agent has the tools we picked, and no other"):
        everyone = set("apply_patch automations edit memory_get memory_search read session_status skills_read web_fetch web_search write".split())
        picked = {"assistant": everyone | {"browser", "sessions_spawn", "sessions_yield", "subagents"} | {f"mail__{tool}" for tool in ["list_available_accounts", "list_mailboxes", "list_emails_metadata", "get_emails_content", "save_draft"]}, "mind": everyone, "body": everyone | {f"wger__{tool}" for tool in json.loads('${builtins.toJSON (import ../server/wger-tools.nix)}')},
                  "engineer": everyone | {"home_backup"}}
        got: dict[str, set[str]] = {agent: set() for agent in picked}
        for r in requests():
            got[who(r)] |= {t["function"]["name"] for t in r["request"].get("tools", [])}
        assert got == picked, {agent: got[agent] ^ picked[agent] for agent in picked}

    with part("everything the model got came through the router"):
        everything = requests()
        assert all(r["agent"].startswith("python-httpx") for r in everything), {r["agent"] for r in everything}
        assert all(r["request"]["model"] == "test-model" and r["request"]["max_completion_tokens"] <= 8192 for r in everything)
        # Whoever the owner writes to answers soon; Vulcan, and Atlas when he works for Mercury, take their time
        efforts = {(who(r), r["request"].get("reasoning_effort")) for r in everything}
        assert efforts == {("assistant", "low"), ("mind", "low"), ("body", "low"), ("body", "xhigh"), ("engineer", "xhigh")}, efforts

    with part("the agents' own words reach the model as we wrote them"):
        for r in everything:
            if "Mercury" in told(r):
                assert "you're a fiduciary to the owner" in told(r).lower(), told(r)[:6000]

    assert not failed, failed
  '';
}
