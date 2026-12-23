# Two people chat over the home's Matrix server, nobody can turn encryption on, the phone gets a push that doesn't carry
# the message, strangers can't register or reach the admin API, and it all holds over a reboot.
{ pkgs, ... }:
let
  lan = import ./lan.nix { inherit pkgs; sites = [ "matrix" "ntfy" ]; };
in
{
  name = "synapse";
  nodes = lan.nodes // {
    home = {
      imports = [ lan.nodes.home ../server/synapse.nix ];
      virtualisation = { memorySize = 3072; diskSize = 6144; cores = 2; };
      # The container must trust the test's certificates, as it trusts Let's Encrypt's in a real home
      virtualisation.oci-containers.containers.synapse = {
        volumes = [ "/var/lib/test-ca.pem:/test-ca.pem:ro" ];
        environment.SSL_CERT_FILE = "/test-ca.pem";
      };
      systemd.services.docker-synapse.serviceConfig.ExecStartPre = [
        "${pkgs.curl}/bin/curl -sk --retry 60 --retry-all-errors --retry-delay 1 -o /var/lib/test-ca.pem https://acme.test:15000/roots/0"
      ];
    };
  };

  testScript = ''
    import json
    from urllib.parse import quote

    CURL = "curl -sS --cacert /tmp/ca.pem"
    CLIENT = "https://matrix.example.org/_matrix/client"
    READY = f"{CURL} --fail {CLIENT}/versions && {CURL} --fail https://ntfy.example.org/v1/health"

    def call(method: str, path: str, body: dict, token: str = "") -> dict:
        return json.loads(phone.succeed(
            f"{CURL} -X {method} -H 'Authorization: Bearer {token}' --json '{json.dumps(body)}' '{CLIENT}/v3/{path}'"
        ))

    def login(user: str) -> str:
        return call("POST", "login", {
            "type": "m.login.password", "identifier": {"type": "m.id.user", "user": user}, "password": f"{user}-pass"
        })["access_token"]

    start_all()
    ${lan.ca}
    phone.wait_until_succeeds(READY, timeout=240)
    for user in ["owner", "agent"]:
        home.succeed(
            "docker exec synapse register_new_matrix_user -c /config/homeserver.yaml --no-admin "
            f"-u {user} -p {user}-pass http://localhost:8008"
        )
    owner, agent = login("owner"), login("agent")

    with subtest("two people chat"):
        room = call("POST", "createRoom", {"invite": ["@owner:example.org"], "preset": "private_chat"}, agent)["room_id"]
        call("POST", f"join/{quote(room)}", {}, owner)
        call("POST", "pushers/set", {
            "kind": "http", "app_id": "test", "app_display_name": "test", "device_display_name": "phone", "lang": "en",
            "pushkey": "https://ntfy.example.org/upPhone?up=1",
            "data": {"url": "https://ntfy.example.org/_matrix/push/v1/notify"},
        }, owner)
        text = {"msgtype": "m.text", "body": "top-secret-words"}
        event = call("PUT", f"rooms/{quote(room)}/send/m.room.message/1", text, agent)["event_id"]
        assert "top-secret-words" in phone.succeed(
            f"{CURL} -H 'Authorization: Bearer {owner}' '{CLIENT}/v3/rooms/{quote(room)}/messages?dir=b'"
        )

    with subtest("encryption is refused, and apps are told not to offer it"):
        locked = {"algorithm": "m.megolm.v1.aes-sha2"}
        refused = call("PUT", f"rooms/{quote(room)}/state/m.room.encryption", locked, agent)
        assert refused["errcode"] == "M_FORBIDDEN", refused
        state = [{"type": "m.room.encryption", "state_key": "", "content": locked}]
        refused = call("POST", "createRoom", {"initial_state": state}, agent)
        assert refused.get("errcode") == "M_FORBIDDEN", refused
        found = json.loads(phone.succeed(f"{CURL} --fail https://example.org/.well-known/matrix/client"))
        assert found == {
            "m.homeserver": {"base_url": "https://matrix.example.org"},
            "io.element.e2ee": {"default": False, "force_disable": True},
        }

    with subtest("the phone gets a push, without the message in it"):
        password = home.succeed("cat /var/lib/otium/ntfy-phone-password").strip()
        topic = f"{CURL} -u phone:{password} 'https://ntfy.example.org/upPhone/json?poll=1'"
        phone.wait_until_succeeds(f"{topic} | grep -F '{event}'", timeout=30)
        assert "top-secret-words" not in phone.succeed(topic)

    with subtest("strangers can't register or reach the admin API"):
        code = f"{CURL} -o /dev/null -w '%{{http_code}}'"
        assert phone.succeed(f"{code} --json '{{}}' {CLIENT}/v3/register") == "403"
        assert phone.succeed(f"{code} https://matrix.example.org/_synapse/admin/v1/server_version") == "404"

    with subtest("messages survive a reboot"):
        home.shutdown()
        home.start()
        phone.wait_until_succeeds(READY, timeout=120)
        assert "top-secret-words" in phone.succeed(
            f"{CURL} -H 'Authorization: Bearer {owner}' '{CLIENT}/v3/rooms/{quote(room)}/messages?dir=b'"
        )
  '';
}
