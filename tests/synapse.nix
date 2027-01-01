# Two people chat over the home's Matrix server, the home locks the owner's keys with their password and writes to them
# itself, the phone gets a push that doesn't carry the message, strangers can't register or reach the admin API, it all
# holds over a reboot, and a new password signs a lost phone out, but not the home's own device for the owner, which keeps
# their keys until the next phone. A laptop that opens the bare domain gets the start page.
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
    CHAT = "DOMAIN=example.org ${pkgs.callPackage ../chat/package.nix { }}/bin/otium-chat"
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

    def messages(token: str, where: str = "") -> str:
        return phone.succeed(f"{CURL} -H 'Authorization: Bearer {token}' '{CLIENT}/v3/rooms/{quote(where or room)}/messages?dir=b'")

    def devices(token: str) -> set[str]:
        return {device["device_id"] for device in call("GET", "devices", {}, token)["devices"]}

    start_all()
    ${lan.ca}
    phone.wait_until_succeeds(READY, timeout=240)
    for user in ["ada", "agent"]:
        home.succeed(f"{ACCOUNT} create {user} 'The {user}'")
    owner, agent = [login(user, password(user))["access_token"] for user in ["ada", "agent"]]

    with subtest("an agent and the owner have one chat, also after an attempt that went wrong"):
        def chats() -> list[str]:
            return json.loads(phone.succeed(f"{CURL} -H 'Authorization: Bearer {agent}' {CLIENT}/v3/joined_rooms"))["joined_rooms"]

        home.succeed(f"{ACCOUNT} chat agent ada")
        chat = home.succeed("cat /var/lib/otium/matrix/agent.room").strip()
        home.succeed("rm /var/lib/otium/matrix/agent.room", f"{ACCOUNT} chat agent ada")
        assert (home.succeed("cat /var/lib/otium/matrix/agent.room").strip(), chats()) == (chat, [chat])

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

    with subtest("a browser gets the start page in its own language, and no page where there's none"):
        for asked, lang in {"": "en", "en-US,en;q=0.9,es;q=0.8": "en", "es-MX,es;q=0.9,en;q=0.8": "es", "ca,es;q=0.9,en;q=0.8": "es"}.items():
            page = phone.succeed(f"{CURL} --fail -H 'Accept-Language: {asked}' https://example.org")
            assert f'<html lang="{lang}">' in page, (asked, page)
        assert phone.succeed(f"{CURL} -o /dev/null -w '%{{http_code}}' https://example.org/nothing") == "404"

    with subtest("the owner's keys are there before their phone, and stay the same at every start"):
        def master_key() -> dict:
            return call("POST", "keys/query", {"device_keys": {"@ada:example.org": []}}, owner)["master_keys"]["@ada:example.org"]["keys"]

        home.succeed(f"{ACCOUNT} keys ada")
        first = master_key()
        phones = home.succeed(f"{ACCOUNT} devices ada")
        home_device = home.succeed("cat /var/lib/otium-chat/ada/device-id").strip()
        home.succeed(f"{ACCOUNT} keys ada", "test ! -e /var/lib/otium/matrix/ada.identity-begun")
        assert master_key() == first
        assert home_device in devices(owner) and home.succeed(f"{ACCOUNT} devices ada") == phones  # it's no phone

    with subtest("the home keeps a phone's keys, its backup and an identity"):
        # Reason: Element X stops at "Confirm your digital identity" if its first upload is refused
        phone_id = (device := login("ada", password("ada")))["device_id"]
        keys = {"user_id": "@ada:example.org", "device_id": phone_id, "algorithms": [], "signatures": {}, "keys": {f"ed25519:{phone_id}": "x"}}
        assert "one_time_key_counts" in call("POST", "keys/upload", {"device_keys": keys}, device["access_token"])
        version = call("GET", "room_keys/version", {}, device["access_token"])["version"]
        session = {"first_message_index": 0, "forwarded_count": 0, "is_verified": True, "session_data": {}}
        kept = call("PUT", f"room_keys/keys/{quote(room)}/one?version={version}", session, device["access_token"])
        assert kept["count"] == 1, kept
        master = {"user_id": "@agent:example.org", "usage": ["master"], "keys": {f"ed25519:{'A' * 43}": "A" * 43}}
        assert call("POST", "keys/device_signing/upload", {"master_key": master}, agent) == {}

    with subtest("the home writes to the owner in the chat it has always had, also after they left it"):
        # Synapse's own notices made it like this: the owner may only read, and Synapse keeps no password for the account
        home.succeed(f"{ACCOUNT} create otium 'Your home'")
        house = login("otium", password("otium"))["access_token"]
        house_room = call("POST", "createRoom", {"preset": "private_chat", "name": "Your home", "invite": ["@ada:example.org"],
                                                 "power_level_content_override": {"users_default": -10}}, house)["room_id"]
        call("POST", f"join/{quote(house_room)}", {}, owner)
        call("POST", f"rooms/{quote(house_room)}/leave", {}, owner)
        home.succeed(f"{ACCOUNT} own-keys otium", f"{ACCOUNT} chat otium ada")
        assert home.succeed("cat /var/lib/otium/matrix/otium.room").strip() == house_room
        for _ in range(2):
            home.succeed(f"{ACCOUNT} notice ada first 'The lights are on.' 'Las luces funcionan.'")
        assert messages(owner, house_room).count("The lights are on.") == 1
        told = json.loads(messages(owner, house_room))["chunk"][0]
        assert told["content"]["msgtype"] == "m.text", told  # a phone stays silent for m.notice
        refused = call("PUT", f"rooms/{quote(house_room)}/send/m.room.message/9", {"msgtype": "m.text", "body": "hello?"}, owner)
        assert refused["errcode"] == "M_FORBIDDEN", refused

    with subtest("once that chat is encrypted only the owner's devices can read it, also a new one, and apps encrypt new chats"):
        for _ in range(2):
            home.succeed(f"{ACCOUNT} encrypt otium")
        assert messages(owner, house_room).count('"m.room.encryption"') == 1
        home.succeed(f"{ACCOUNT} notice ada second 'The door is open.' 'La puerta está abierta.'")
        assert "The door is open." not in messages(owner, house_room)
        home.succeed(f"{ACCOUNT} keys ada")  # as when a phone signs up (owner-keys.nix)
        assert home.succeed(f"{CHAT} read ada {house_room}").count("The door is open.") == 1  # a device that wasn't there then
        found = json.loads(phone.succeed(f"{CURL} --fail https://example.org/.well-known/matrix/client"))
        assert found == {"m.homeserver": {"base_url": "https://matrix.example.org"}}

    with subtest("the phone gets a push, without the message in it"):
        ntfy = home.succeed("cat /var/lib/otium/ntfy-phone-password").strip()
        topic = f"{CURL} -u phone:{ntfy} 'https://ntfy.example.org/upPhone/json?poll=1'"
        for sent in [event, told["event_id"]]:
            phone.wait_until_succeeds(f"{topic} | grep -F '{sent}'", timeout=30)
        assert "top-secret-words" not in phone.succeed(topic)

    with subtest("a home with many apps signs in at once, and a guesser doesn't"):
        assert all("access_token" in login("agent", password("agent")) for _ in range(20))
        assert "M_LIMIT_EXCEEDED" in [login("ada", "wrong").get("errcode") for _ in range(8)]
        time.sleep(30)  # or the owner's own next sign-in is refused too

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
        lost = call("GET", "account/whoami", {}, owner)["device_id"]
        call("PUT", f"devices/{lost}", {"display_name": "OTIUM home"}, owner)  # whoever has the phone can call it that
        home.succeed(f"{ACCOUNT} new-password ada")
        assert "M_UNKNOWN_TOKEN" in messages(owner)
        assert login("ada", old)["errcode"] == "M_FORBIDDEN"
        found = (new := login("ada", password("ada")))["access_token"]
        assert "top-secret-words" in messages(found)

    with subtest("the keys move to the new password, and stay the owner's own"):
        home.succeed(f"{ACCOUNT} keys ada", "test ! -e /var/lib/otium/matrix/ada.old")
        owner = found
        assert (master_key(), devices(owner)) == (first, {home_device, new["device_id"]})

    with subtest("when the owner locks the keys with something of their own, the home's device goes, and the home says so once"):
        home.succeed("cd /var/lib/otium/matrix && rm ada.recovery && echo something-else > ada")
        before = messages(owner, house_room).count('"m.room.encrypted"')
        for _ in range(2):
            home.succeed(f"{ACCOUNT} keys ada")
        assert devices(owner) == {new["device_id"]}  # Element X sends nothing while they have one that isn't signed
        assert messages(owner, house_room).count('"m.room.encrypted"') == before + 1
  '';
}
