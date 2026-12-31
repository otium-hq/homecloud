# An agent asks about the backup, starts one or proposes a place for it. Whatever a tricked agent sends, even straight to the
# socket, it gets no key, changes nothing and learns nothing about the home's network.
agents:
{ pkgs, ... }:
let
  cfg = import ../cfg.nix;
in
{
  name = "agent-door";

  nodes = {
    home = {
      imports = [ ../server/agents.nix ../server/backup-door.nix ];
      otium.workspaces = agents;
      otium.model = { url = "http://127.0.0.1:9000/v1"; name = "none"; }; # nobody thinks here; it's what makes the agents
      otium.lanInterface = "eth1";
      systemd.tmpfiles.rules = [ "C /boot/otium-home.json 0600 - - - ${pkgs.callPackage ./home.nix { }}" ];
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
    RAW = "const d=require('net').connect({path:'/run/agent-door/backup',allowHalfOpen:true},()=>d.end(process.argv[1]));d.pipe(process.stdout)"

    # OpenClaw takes a direct call only from inside its container
    CALL = f"fetch('{GATEWAY}/tools/invoke',{{method:'POST',headers:{{'content-type':'application/json',authorization:'Bearer '+process.argv[1]}},body:process.argv[2]}}).then(async r=>console.log(r.status,await r.text()))"

    def tool(agent: str = "engineer", **args: str) -> str:
        body = shlex.quote(json.dumps({"tool": "home_backup", "agentId": agent, "args": args}))
        return home.succeed(f"docker exec openclaw node -e {shlex.quote(CALL)} $(cat /var/lib/openclaw/token) {body}")

    def shell(words: str) -> str:
        """What an agent with a shell can do without the tool."""
        return home.succeed(f"docker exec openclaw node -e {shlex.quote(RAW)} {shlex.quote(words)}")

    start_all()
    home.wait_for_unit("docker-openclaw.service", timeout=600)
    home.wait_until_succeeds(f"curl -sf {GATEWAY}/readyz", timeout=300)

    with subtest("agents whose accounts came late have their passwords all the same"):
        home.wait_until_succeeds("test -e /run/failed && ! grep missing /var/lib/openclaw/secrets.json", timeout=300)
        home.wait_until_succeeds(f"curl -sf {GATEWAY}/readyz", timeout=300)

    with subtest("only Vulcan has the tool"):
        answer = tool(action="status")
        assert "no backup is set up" in answer, answer
        answer = tool(agent="assistant", action="status")
        assert answer.startswith("404 "), answer

    with subtest("nothing else is on offer, not even straight at the socket"):
        for words in ["sheet", "plan", "restore", "use drive", "use s3\ns3.example.com\nhomes\nid\nsecret", "status; sheet", ""]:
            answer = shell(words)
            assert "only status, now, propose and without-photos" in answer, answer
        home.fail("docker exec openclaw ls /run/backup-door")

    with subtest("it can't point the backup into the home"):
        for address in ["192.168.1.1", "127.0.0.1:9000", "localhost", "router.lan", "otium.local", "http://s3.example.com", "[::1]", "$(id).example.com", ""]:
            answer = shell(f"propose\n{address}\nhomes")
            assert "isn't a public address" in answer, answer
        home.fail("test -e /var/lib/otium-backup/proposal")

    with subtest("the owner sees a proposal on the page, for a day"):
        answer = tool(action="propose", endpoint="s3.example.com", bucket="our-home")
        assert "presses the power button" in answer and "accept" not in answer, answer
        home.send_monitor_command("system_powerdown")
        page = laptop.wait_until_succeeds(f"curl -sS --fail {PAGE}", timeout=30)
        assert "https://s3.example.com/our-home" in page, page
        home.succeed("touch -d '25 hours ago' /var/lib/otium-backup/proposal")
        assert "our-home" not in laptop.succeed(f"curl -sS --fail {PAGE}")
        home.fail("test -e /var/lib/otium-backup/sheet")

    with subtest("it can't keep the server busy, and an odd failure tells it no details"):
        answer = tool(action="now")
        assert "no backup is set up" in answer and "presses the power button" in answer, answer
        home.succeed("echo RESTIC_REPOSITORY=s3:https://s3.example.com/hidden > /var/lib/otium-backup/sheet")
        assert "yes: it's starting" in tool(action="now")
        assert "in the last hour" in shell("now")
        home.succeed("systemctl stop restic-backups-home.service",
                     "echo 'restic says: Fatal: hidden' > /var/lib/otium-backup/problem")
        answer = tool(action="status")
        assert "something unexpected" in answer and "hidden" not in answer, answer
  '';
}
