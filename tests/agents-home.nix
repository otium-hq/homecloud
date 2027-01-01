# What the tests about the agents' encryption keys share: a home with a model, and the first steps.
{ pkgs, lib, agents }:
let
  cfg = import ../cfg.nix;
in
{
  home = {
    imports = [ ../server/agents.nix ../server/sign-out.nix ];
    otium.workspaces = agents;
    # Reason: in the home, so the model's log has each message as it was written, without made-up names in it
    otium.model = { url = "http://172.17.0.1:9000/v1"; name = "test-model"; contextTokens = 131072; inHome = true; };
    systemd.services.provider = { wantedBy = [ "multi-user.target" ]; serviceConfig.ExecStart = "${pkgs.nodejs}/bin/node ${./fake-provider.mjs}"; };
    networking.firewall.interfaces.docker0.allowedTCPPorts = [ 9000 ];
    networking.hostName = lib.mkForce "home";
    systemd.tmpfiles.rules = [ "C /boot/otium-home.json 0600 - - - ${pkgs.callPackage ./home.nix { }}" ];
    virtualisation = { memorySize = 8192; cores = 8; diskSize = 40960; };
  };

  script = ''
    import json
    import shlex
    import time

    MATRIX = "http://127.0.0.1:${toString cfg.synapse.port}/_matrix/client/v3"
    AGENTS = ["mercury", "minerva", "atlas", "vulcan"]

    def call(method: str, path: str, body: dict | None = None, token: str = "") -> dict:
        data = "" if body is None else f"--json {shlex.quote(json.dumps(body))}"
        return json.loads(home.succeed(f"curl -sS --fail-with-body -X {method} -H 'Authorization: Bearer {token}' {data} '{MATRIX}/{path}'"))

    def sign_in() -> str:
        """A token for the owner's own chat account."""
        login = {"type": "m.login.password", "identifier": {"type": "m.id.user", "user": "ada"},
                 "password": home.succeed("cat /var/lib/otium/matrix/ada").strip()}
        return call("POST", "login", login)["access_token"]

    def room(login: str) -> str:
        return home.succeed(f"cat /var/lib/otium/matrix/{login}.room").strip()

    def up(what: str) -> None:
        start = time.monotonic()
        home.wait_until_succeeds("curl -sf http://127.0.0.1:${toString cfg.openclaw.port}/readyz", timeout=1500)
        print(f"MEASURED {what}: the agents are back after {time.monotonic() - start:.0f}s")
        print(home.succeed("journalctl -b -u docker-openclaw.service -o cat | grep -E '^(new-device|waited|(mercury|minerva|atlas|vulcan)[: ])' || true"))

  '';
}
