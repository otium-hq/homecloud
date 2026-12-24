# OpenClaw's gateway answers on the home's domain, opens only to its token, reaches model-router, keeps
# its token out of its environment, and keeps it over a reboot.
{ pkgs, ... }:
let
  lan = import ./lan.nix { inherit pkgs; sites = [ "openclaw" ]; };
in
{
  name = "openclaw";
  nodes = lan.nodes // {
    # The phone also plays model-router
    phone = {
      imports = [ lan.nodes.phone ];
      networking.firewall.allowedTCPPorts = [ 9000 ];
      systemd.services.fake-model = {
        wantedBy = [ "multi-user.target" ];
        serviceConfig.ExecStart = "${pkgs.nodejs}/bin/node ${./fake-model.mjs}";
      };
    };
    home = { nodes, ... }: {
      imports = [ lan.nodes.home ../server/openclaw.nix ];
      otium.openclaw.model = { baseUrl = "http://${nodes.phone.networking.primaryIPAddress}:9000/v1"; name = "test-model"; contextTokens = 32000; };
      virtualisation = { memorySize = 4096; diskSize = 10240; cores = 2; };
    };
  };

  testScript = ''
    import json
    from datetime import UTC, datetime

    READY = "curl -sS --fail --cacert /tmp/ca.pem https://openclaw.example.org/readyz"
    HEALTH = "docker exec openclaw node dist/index.js gateway health --token"

    def token() -> str:
        return home.succeed("cat /var/lib/openclaw/token").strip()

    start_all()
    ${lan.ca}
    home.wait_for_unit("docker-openclaw.service")

    with subtest("the gateway is ready on the home's domain"):
        phone.wait_until_succeeds(READY, timeout=180)

    with subtest("it opens to its token and to no other"):
        first = token()
        assert len(first) == 64
        home.succeed(f"{HEALTH} {first}")
        home.fail(f"{HEALTH} wrong")

    with subtest("a reminder at 8 comes at 8 at home, in winter and in summer"):
        for month, utc_hour in [(1, 14), (7, 13)]:
            job = json.loads(home.succeed(
                "docker exec openclaw node dist/index.js cron add --name bins --message hi --no-deliver --exact --json"
                f" --cron '0 8 15 {month} *' --token {first}"
            ))
            due = datetime.fromtimestamp(job["state"]["nextRunAtMs"] / 1000, UTC)
            assert (due.month, due.day, due.hour, due.minute) == (month, 15, utc_hour, 0), job

    with subtest("model-router answers"):
        reply = home.succeed(
            "docker exec openclaw node dist/index.js agent --agent main --session-id check --message hi --json"
        )
        assert "smoke-ok" in reply, reply

    with subtest("the token isn't in the environment an agent's commands would inherit"):
        assert first not in home.succeed("docker exec openclaw env")

    with subtest("the token survives a reboot"):
        home.shutdown()
        home.start()
        home.wait_for_unit("docker-openclaw.service")
        phone.wait_until_succeeds(READY, timeout=180)
        assert token() == first
        # Reason: right after a boot the gateway is too busy to answer in the 10 s its command waits: 13 to 24 s in five runs on
        # nixvm. A wrong token never gets in
        home.wait_until_succeeds(f"{HEALTH} {first}", timeout=120)
  '';
}
