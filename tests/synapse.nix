# Two people chat over the home's Matrix server, nobody can turn encryption on, the phone gets a push that doesn't carry
# the message, strangers can't register or reach the admin API, it all holds over a reboot, and a new password signs a
# lost phone out. A laptop that opens the bare domain gets the start page.
{ pkgs, ... }:
let
  lan = import ./lan.nix { inherit pkgs; sites = [ "matrix" "ntfy" ]; };
in
{
  name = "synapse";
  nodes = lan.nodes // {
    home = {
      imports = [ lan.nodes.home ../server/start-page.nix ../server/synapse.nix ];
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
    import time
    from urllib.parse import quote

    CURL = "curl -sS --cacert /tmp/ca.pem"
    CLIENT = "https://matrix.example.org/_matrix/client"
    ACCOUNT = "DOMAIN=example.org ${pkgs.callPackage ../server/matrix-account.nix { }}/bin/otium-matrix-account"
    READY = f"{CURL} --fail {CLIENT}/versions && {CURL} --fail https://ntfy.example.org/v1/health"

    def call(method: str, path: str, body: dict, token: str = "", app: str = "test") -> dict:
        return json.loads(phone.succeed(
            f"{CURL} -A '{app}' -X {method} -H 'Authorization: Bearer {token}' --json '{json.dumps(body)}' '{CLIENT}/v3/{path}'"
        ))

    def password(user: str) -> str:
        return home.succeed(f"cat /var/lib/otium/matrix/{user}").strip()

    def login(user: str, secret: str) -> dict:
        return call("POST", "login", {
            "type": "m.login.password", "identifier": {"type": "m.id.user", "user": user}, "password": secret
        })

    def messages(token: str) -> str:
        return phone.succeed(
            f"{CURL} -H 'Authorization: Bearer {token}' '{CLIENT}/v3/rooms/{quote(room)}/messages?dir=b'"
        )

    start_all()
    ${lan.ca}
    phone.wait_until_succeeds(READY, timeout=240)
    for user in ["ada", "agent"]:
        home.succeed(f"{ACCOUNT} create {user} 'The {user}'")
    owner, agent = [login(user, password(user))["access_token"] for user in ["ada", "agent"]]

    with subtest("an agent gets its chat with the owner, also after an attempt that went wrong"):
        home.succeed("echo null > /var/lib/otium/matrix/agent.room.tmp", f"{ACCOUNT} chat agent ada")
        assert home.succeed("cat /var/lib/otium/matrix/agent.room").startswith("!")

    with subtest("two people chat"):
        room = call("POST", "createRoom", {"invite": ["@ada:example.org"], "preset": "private_chat"}, agent)["room_id"]
        call("POST", f"join/{quote(room)}", {}, owner)
        call("POST", "pushers/set", {
            "kind": "http", "app_id": "test", "app_display_name": "test", "device_display_name": "phone", "lang": "en",
            "pushkey": "https://ntfy.example.org/upPhone?up=1",
            "data": {"url": "https://ntfy.example.org/_matrix/push/v1/notify"},
        }, owner)
        text = {"msgtype": "m.text", "body": "top-secret-words"}
        event = call("PUT", f"rooms/{quote(room)}/send/m.room.message/1", text, agent)["event_id"]
        assert "top-secret-words" in messages(owner)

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

    with subtest("a browser gets the start page in its own language, and no page where there's none"):
        for asked, lang in {"": "en", "en-US,en;q=0.9,es;q=0.8": "en", "es-MX,es;q=0.9,en;q=0.8": "es", "ca,es;q=0.9,en;q=0.8": "es"}.items():
            page = phone.succeed(f"{CURL} --fail -H 'Accept-Language: {asked}' https://example.org")
            assert f'<html lang="{lang}">' in page, (asked, page)
        assert phone.succeed(f"{CURL} -o /dev/null -w '%{{http_code}}' https://example.org/nothing") == "404"

    with subtest("no identity keys or key backup are kept, so Element X never asks a second phone to confirm itself"):
        keys = {"master_key": {"user_id": "@ada:example.org", "usage": ["master"], "keys": {"ed25519:x": "x"}}}
        assert call("POST", "keys/device_signing/upload", keys, owner)["errcode"] == "M_FORBIDDEN"
        backup = {"algorithm": "m.megolm_backup.v1.curve25519-aes-sha2", "auth_data": {"public_key": "x"}}
        asked = time.monotonic()
        assert call("POST", "room_keys/version", backup, owner)["errcode"] == "M_FORBIDDEN"
        assert time.monotonic() - asked > 2.9  # sooner, and Element X now and then asks the first phone's owner to confirm themselves
        assert call("PUT", "room_keys/keys/room/session?version=1", {}, owner)["errcode"] == "M_FORBIDDEN"
        assert call("POST", "keys/query", {"device_keys": {"@ada:example.org": []}}, owner)["master_keys"] == {}

    with subtest("Element X can only register a phone its identity has signed, or it locks its owner out right after signing in"):
        device = login("ada", password("ada"))
        phone_id = device["device_id"]

        def register(signers: list[str]) -> dict:
            keys = {"user_id": "@ada:example.org", "device_id": phone_id, "algorithms": [], "keys": {f"ed25519:{phone_id}": "x"},
                    "signatures": {"@ada:example.org": {f"ed25519:{signer}": "x" for signer in signers}}}
            return call("POST", "keys/upload", {"device_keys": keys}, device["access_token"], app="Element X/26.12.0 (Android 16)")

        def signatures() -> int:
            known = call("POST", "keys/query", {"device_keys": {"@ada:example.org": []}}, owner)["device_keys"]
            return len(known["@ada:example.org"].get(phone_id, {}).get("signatures", {}).get("@ada:example.org", {}))

        assert register([phone_id])["retry_after_ms"] == 500
        assert "one_time_key_counts" in register([phone_id, "identity"])
        assert signatures() == 2, signatures()
        assert register([phone_id])["errcode"] == "M_LIMIT_EXCEEDED"  # it sends the old one again
        assert signatures() == 2, signatures()

    with subtest("the phone's ordinary device keys still work"):
        device = login("ada", password("ada"))
        named = {"user_id": "@ada:example.org", "device_id": device["device_id"]}
        mine = named | {"algorithms": [], "keys": {f"ed25519:{device['device_id']}": "x"}, "signatures": {}}
        assert "one_time_key_counts" in call("POST", "keys/upload", {"device_keys": mine}, device["access_token"])
        known = call("POST", "keys/query", {"device_keys": {"@ada:example.org": []}}, owner)
        assert device["device_id"] in known["device_keys"]["@ada:example.org"], known

    with subtest("the phone gets a push, without the message in it"):
        ntfy = home.succeed("cat /var/lib/otium/ntfy-phone-password").strip()
        topic = f"{CURL} -u phone:{ntfy} 'https://ntfy.example.org/upPhone/json?poll=1'"
        phone.wait_until_succeeds(f"{topic} | grep -F '{event}'", timeout=30)
        assert "top-secret-words" not in phone.succeed(topic)

    with subtest("strangers can't register or reach the admin API"):
        code = f"{CURL} -o /dev/null -w '%{{http_code}}'"
        assert phone.succeed(f"{code} --json '{{}}' {CLIENT}/v3/register") == "403"
        assert phone.succeed(f"{code} https://matrix.example.org/_synapse/admin/v1/server_version") == "404"

    with subtest("messages survive a reboot, and a password changed in an app goes back to the home's"):
        was = {"type": "m.login.password", "identifier": {"type": "m.id.user", "user": "ada"}, "password": password("ada")}
        assert call("POST", "account/password", {"auth": was, "new_password": "my own words", "logout_devices": False}, owner) == {}
        home.shutdown()
        home.start()
        phone.wait_until_succeeds(READY, timeout=120)
        home.succeed(f"{ACCOUNT} create ada 'The ada'")  # as every boot does; it must not sign anyone out
        assert "access_token" in login("ada", password("ada"))
        assert "top-secret-words" in messages(owner)

    with subtest("a new password signs the lost phone out, and the new phone still has the messages"):
        old = password("ada")
        home.succeed("docker stop synapse")
        home.fail(f"{ACCOUNT} new-password ada")
        home.succeed("systemctl restart docker-synapse")
        phone.wait_until_succeeds(READY, timeout=120)
        assert "top-secret-words" in messages(owner)
        home.succeed(f"{ACCOUNT} new-password ada")
        assert "M_UNKNOWN_TOKEN" in messages(owner)
        assert login("ada", old)["errcode"] == "M_FORBIDDEN"
        assert "top-secret-words" in messages(login("ada", password("ada"))["access_token"])
  '';
}
