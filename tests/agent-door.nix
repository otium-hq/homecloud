# An agent asks about the backup, starts one or proposes a place for it, and looks at updates or starts them. Whatever a tricked
# agent sends, even straight to the socket, it gets no key, changes nothing and learns nothing about the home's network.
agents:
{ pkgs, ... }:
let
  cfg = import ../cfg.nix;
  otium-chat = pkgs.callPackage ../chat/package.nix { };
  notes = "/var/lib/otium/router-update.json";
in
{
  name = "agent-door";

  nodes = {
    home = {
      imports = [ ../server/agents.nix ../server/backup-door.nix ../server/router-tell.nix ];
      otium.workspaces = agents;
      otium.model = { url = "http://127.0.0.1:9000/v1"; name = "none"; }; # nobody thinks here; it's what makes the agents
      otium.lanInterface = "eth1";
      systemd.tmpfiles.rules = [ "C /boot/otium-home.json 0600 - - - ${pkgs.callPackage ./home.nix { }}" ];
      # Stand-ins for the router's update, which has a test of its own (../router/test-update.nix), and for the look at the router
      systemd.services.update-router.script = "cp /root/notes ''${notes}";
      systemd.services.claim-router = { script = "true"; startLimitIntervalSec = 0; }; # it runs far more often here
      systemd.services.router-tell.startLimitIntervalSec = 0;
      systemd.services."agent-door@".environment.NOW = "1200"; # by day, whenever this test runs
      # The agents' accounts fail the first time, as when chat is slow
      systemd.services.agent-accounts.serviceConfig.ExecStartPre = pkgs.writeShellScript "fails-once" "test -e /run/failed || { touch /run/failed; exit 1; }";
      virtualisation = { memorySize = 10240; cores = 4; diskSize = 30720; };
    };
    laptop = { };
  };

  testScript = { nodes, ... }: ''
    import json
    import shlex

    GATEWAY = "http://127.0.0.1:${toString cfg.openclaw.port}"
    PAGE = "http://${nodes.home.networking.primaryIPAddress}:${toString cfg.signup.codePort}/backup"
    RAW = "const d=require('net').connect({path:'/run/agent-door/ask',allowHalfOpen:true},()=>d.end(process.argv[1]));d.pipe(process.stdout)"

    # OpenClaw takes a direct call only from inside its container
    CALL = f"fetch('{GATEWAY}/tools/invoke',{{method:'POST',headers:{{'content-type':'application/json',authorization:'Bearer '+process.argv[1]}},body:process.argv[2]}}).then(async r=>console.log(r.status,await r.text()))"

    def tool(agent: str = "engineer", name: str = "home_backup", **args: str) -> str:
        body = shlex.quote(json.dumps({"tool": name, "agentId": agent, "args": args}))
        return home.succeed(f"docker exec openclaw node -e {shlex.quote(CALL)} $(cat /var/lib/openclaw/token) {body}")

    def shell(words: str) -> str:
        """What an agent with a shell can do without the tool."""
        return home.succeed(f"docker exec openclaw node -e {shlex.quote(RAW)} {shlex.quote(words)}")

    def told() -> list[str]:
        """What the home itself said to the owner about the router"""
        lines = home.succeed("set -a && . /run/otium/home.env && ${otium-chat}/bin/otium-chat read ada $(cat /var/lib/otium/matrix/otium.room) --keys /var/lib/otium-chat/ada")
        return [body for body in (json.loads(line)["body"] for line in lines.splitlines()) if "router" in body]

    def router_update_ended(how: str) -> str:
        return json.dumps({"tries": {"2": 1}, "last": {"from": 1, "to": 2, "ended": how}})

    start_all()
    home.wait_for_unit("docker-openclaw.service", timeout=600)
    home.wait_until_succeeds(f"curl -sf {GATEWAY}/readyz", timeout=300)

    with subtest("agents whose accounts came late have their passwords all the same"):
        home.wait_until_succeeds("test -e /run/failed && ! grep missing /var/lib/openclaw/secrets.json", timeout=300)
        home.wait_until_succeeds(f"curl -sf {GATEWAY}/readyz", timeout=300)

    with subtest("only Vulcan has the tool"):
        answer = tool(action="status")
        assert "no backup is set up" in answer, answer
        for name, args in {"home_backup": {"action": "status"}, "home_update": {"what": "home", "action": "look"}}.items():
            answer = tool(agent="assistant", name=name, **args)
            assert answer.startswith("404 "), answer

    with subtest("nothing else is on offer, not even straight at the socket"):
        for words in ["sheet", "plan", "restore", "use drive", "use s3\ns3.example.com\nhomes\nid\nsecret", "status; sheet", ""]:
            answer = shell(words)
            assert "only status, now, propose, without-photos and update" in answer, answer
        home.fail("docker exec openclaw ls /run/backup-door")

    with subtest("it can't point the backup into the home"):
        for address in ["192.168.1.1", "127.0.0.1:9000", "localhost", "router.lan", "otium.local", "http://s3.example.com", "[::1]", "$(id).example.com", ""]:
            answer = shell(f"propose\n{address}\nhomes")
            assert "isn't a public address" in answer, answer
        home.fail("test -e /var/lib/otium-backup/proposal")

    with subtest("the owner sees a proposal on the page, for a day"):
        answer = tool(action="propose", endpoint="s3.example.com", bucket="our-home")
        assert "https://openclaw.example.org/backup" in answer, answer
        home.send_monitor_command("system_powerdown")
        page = laptop.wait_until_succeeds(f"curl -sS --fail {PAGE}", timeout=30)
        assert "https://s3.example.com/our-home" in page, page
        home.succeed("touch -d '25 hours ago' /var/lib/otium-backup/proposal")
        assert "our-home" not in laptop.succeed(f"curl -sS --fail {PAGE}")
        home.fail("test -e /var/lib/otium-backup/sheet")

    with subtest("it can't keep the server busy, and an odd failure tells it no details"):
        answer = tool(action="now")
        assert "no backup is set up" in answer and "https://openclaw.example.org/backup" in answer, answer
        home.succeed("echo RESTIC_REPOSITORY=s3:https://s3.example.com/hidden > /var/lib/otium-backup/sheet")
        assert "yes: it's starting" in tool(action="now")
        assert "in the last hour" in shell("now")
        home.succeed("systemctl stop restic-backups-home.service",
                     "echo 'restic says: Fatal: hidden' > /var/lib/otium-backup/problem")
        answer = tool(action="status")
        assert "something unexpected" in answer and "hidden" not in answer, answer
        assert "https://openclaw.example.org/backup" in answer, answer  # a broken backup needs a new place

    with subtest("looking at an update starts nothing"):
        assert "not switched on" in tool(name="home_update", what="home", action="start")
        home.succeed("""echo '{"internet": "not-ours", "image": 1, "newest": 2, "update": false}' > /run/otium/router.json""")
        answer = tool(name="home_update", what="router", action="start")
        assert "no: the router was set up by another home" in answer, answer
        home.succeed("""echo '{"internet": "public", "image": 1, "newest": 2, "update": true}' > /run/otium/router.json""", "echo '{}' > ${notes}")
        answer = tool(name="home_update", what="router", action="look")
        assert "runs image 1, and 2 is here" in answer and "Wi-Fi and internet are away" in answer, answer
        home.fail("systemctl is-active update-asked.timer")

    with subtest("Vulcan starts one, in time to say so first, and the owner hears how it went"):
        home.succeed(f"echo '{router_update_ended('updated')}' > /root/notes")
        answer = tool(name="home_update", what="router", action="start")
        assert "yes: it starts in 2 minutes" in answer and "Wi-Fi and internet are away" in answer, answer
        assert "running, or starts in a moment" in tool(name="home_update", what="router", action="start")
        home.sleep(60)
        home.succeed("systemctl start claim-router", "test ! -e /var/lib/otium/router-asked")
        home.wait_until_succeeds("grep updated ${notes}", timeout=90)
        home.wait_until_fails("systemctl is-active update-asked.service", timeout=30)
        home.succeed("systemctl start claim-router")
        home.wait_until_succeeds("test ! -e /var/lib/otium/router-asked", timeout=60)
        assert told() == ["Your router is up to date. Wi-Fi and internet work."], told()

    with subtest("after a normal night they hear only of one that failed, once"):
        for how in ["updated", "went back", "went back"]:
            home.succeed(f"echo '{router_update_ended(how)}' > ${notes}", "systemctl start claim-router router-tell")
        assert len(told()) == 2 and "didn't work" in told()[1], told()

    with subtest("at night there's no start by hand"):
        home.succeed("mkdir -p /run/systemd/system/agent-door@.service.d", "printf '[Service]\nEnvironment=NOW=0300\n' > /run/systemd/system/agent-door@.service.d/night.conf", "systemctl daemon-reload")
        assert "about to" in shell("update\nrouter\nstart")
        home.fail("systemctl is-active update-asked.timer")
  '';
}
