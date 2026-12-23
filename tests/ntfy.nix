# ntfy on the home's domain: strangers can't publish, and a Matrix push reaches a UnifiedPush topic.
{ pkgs, ... }:
let
  lan = import ./lan.nix { inherit pkgs; sites = [ "ntfy" ]; };
in
{
  name = "ntfy";
  nodes = lan.nodes // {
    home = {
      imports = [ lan.nodes.home ../server/ntfy.nix ];
      virtualisation = { memorySize = 2048; diskSize = 4096; };
    };
  };

  testScript = ''
    import json

    CURL = "curl -sS --cacert /tmp/ca.pem"
    URL = "https://ntfy.example.org"

    start_all()
    ${lan.ca}
    home.wait_for_unit("docker-ntfy.service")
    phone.wait_until_succeeds(f"{CURL} {URL}/v1/health | grep '\"healthy\":true'", timeout=90)

    with subtest("a stranger can't publish to an ordinary topic"):
        assert phone.succeed(f"{CURL} -o /dev/null -w '%{{http_code}}' -d hi {URL}/otium-check") == "403"

    with subtest("a Matrix push reaches the phone's topic"):
        push = json.dumps({"notification": {"devices": [{"pushkey": f"{URL}/upCheck?up=1"}]}})
        got = json.loads(phone.succeed(f"{CURL} -d '{push}' {URL}/_matrix/push/v1/notify"))
        assert got == {"rejected": []}, got
        assert "upCheck?up=1" in phone.succeed(f"{CURL} '{URL}/upCheck/json?poll=1&since=1m'")
  '';
}
