# OpenClaw's gateway answers on the home's domain, opens only to its token, and keeps that token over a reboot.
{ pkgs, ... }:
let
  lan = import ./lan.nix { inherit pkgs; sites = [ "openclaw" ]; };
in
{
  name = "openclaw";
  nodes = lan.nodes // {
    home = {
      imports = [ lan.nodes.home ../server/openclaw.nix ];
      virtualisation = { memorySize = 4096; diskSize = 10240; cores = 2; };
    };
  };

  testScript = ''
    READY = "curl -sS --fail --cacert /tmp/ca.pem https://openclaw.example.org/readyz"
    HEALTH = "docker exec openclaw node dist/index.js gateway health --token"

    def token() -> str:
        return home.succeed("cut -d= -f2 /var/lib/openclaw/gateway.env").strip()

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

    with subtest("the token survives a reboot"):
        home.shutdown()
        home.start()
        home.wait_for_unit("docker-openclaw.service")
        phone.wait_until_succeeds(READY, timeout=180)
        assert token() == first
        home.succeed(f"{HEALTH} {first}")
  '';
}
