# ntfy on the home's domain: strangers can't publish, a Matrix push reaches a UnifiedPush topic, and a stranger who
# hits the rate limit doesn't hold up the home's own pushes.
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

  testScript = { nodes, ... }: ''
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
        login = "phone:" + home.succeed("cat /var/lib/otium/ntfy-phone-password").strip()
        push = json.dumps({"notification": {"devices": [{"pushkey": f"{URL}/upCheck?up=1"}]}})
        got = json.loads(phone.succeed(f"{CURL} -d '{push}' {URL}/_matrix/push/v1/notify"))
        assert got == {"rejected": []}, got
        assert "upCheck?up=1" in phone.succeed(f"{CURL} -u {login} '{URL}/upCheck/json?poll=1&since=1m'")

    with subtest("nobody can store a file"):
        code = phone.succeed(f"head -c 9000 /dev/urandom | {CURL} -o /dev/null -w '%{{http_code}}' -T - {URL}/upCheck")
        assert code == "400", code

    with subtest("a stranger hits the limit, even posing as one of the home's containers"):
        codes = phone.succeed(
            f"for i in $(seq 80); do {CURL} -o /dev/null -w '%{{http_code}}\n' -H 'X-Forwarded-For: 172.17.0.2' "
            f"-d hi '{URL}/upStranger?up=1'; done"
        ).split()
        assert codes[0] == "200" and codes[-1] == "429", codes

    with subtest("the home's own containers still push, past the stranger's limit"):
        home.succeed(
            "docker run --rm --add-host ntfy.example.org:${nodes.home.networking.primaryIPAddress} --entrypoint sh "
            "${nodes.home.virtualisation.oci-containers.containers.ntfy.image} -c 'for i in $(seq 80); do "
            f"wget -q -O /dev/null --no-check-certificate --post-data=hi \"{URL}/upHome?up=1\" || exit 1; done'"
        )
  '';
}
