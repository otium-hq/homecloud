# OpenClaw's gateway answers on the home's domain, opens only to its token, reaches the hosted model in the owner's
# settings file, keeps both secrets out of its environment, and keeps its token over a reboot.
{ pkgs, ... }:
let
  lan = import ./lan.nix { inherit pkgs; sites = [ "openclaw" ]; };
in
{
  name = "openclaw";
  nodes = lan.nodes // {
    # The phone also plays the hosted model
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
      otium.openclaw.modelFile = "/etc/model.json";
      environment.etc."model.json".text = builtins.toJSON {
        base_url = "http://${nodes.phone.networking.primaryIPAddress}:9000/v1";
        model = "test-model";
        api_key = "model-secret";
      };
      virtualisation = { memorySize = 4096; diskSize = 10240; cores = 2; };
    };
  };

  testScript = ''
    import json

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

    with subtest("the hosted model answers with the owner's key"):
        run = json.loads(home.succeed(
            "docker exec openclaw node dist/index.js infer model run --model online/test-model --prompt hi --json"
        ))
        assert run["outputs"][0]["text"] == "smoke-ok", run

    with subtest("neither secret is in the environment an agent's commands would inherit"):
        env = home.succeed("docker exec openclaw env")
        assert first not in env and "model-secret" not in env

    with subtest("the token survives a reboot"):
        home.shutdown()
        home.start()
        home.wait_for_unit("docker-openclaw.service")
        phone.wait_until_succeeds(READY, timeout=180)
        assert token() == first
        home.succeed(f"{HEALTH} {first}")
  '';
}
