# A lost phone loses every service: when a new phone takes over, even with one app broken and a power cut halfway, and
# at once when its owner asks. The new phone gets nothing before that.
{ pkgs, ... }:
let
  ports = import ../cfg.nix;
  otium-chat = pkgs.callPackage ../chat/package.nix { };
  lan = import ./lan.nix { inherit pkgs; sites = [ "immich" "matrix" "ntfy" "paperless" "radicale" "signup" "vault" "wger" ]; };
in
{
  name = "sign-out";
  nodes = lan.nodes // {
    home = {
      imports = [ lan.nodes.home ../server/code-page.nix ../server/sign-out.nix ];
      virtualisation = { memorySize = 6144; cores = 3; diskSize = 20480; };
      otium.lanInterface = "eth1";
      # Stands in for Atlas's way into wger, which reads the token when it starts
      systemd.services.docker-wger-mcp = {
        wantedBy = [ "multi-user.target" ];
        after = [ "owner-accounts.service" ];
        serviceConfig = { Type = "oneshot"; RemainAfterExit = true; ExecStart = "${pkgs.coreutils}/bin/cp /var/lib/otium/wger/ada.token /run/atlas"; };
      };
    };
  };

  testScript = { nodes, ... }: ''
    import json
    import re

    CURL = "curl -sS --cacert /tmp/ca.pem --max-time 20"
    PAGE = "http://${nodes.home.networking.primaryIPAddress}:${toString ports.signup.codePort}"
    TOKEN = json.load(open("${pkgs.callPackage ./home.nix { }}"))["enrol_token"]
    MATRIX = "https://matrix.example.org/_matrix/client/v3"
    FIRST, SECOND, THIRD, FOURTH = "1" * 32, "2" * 32, "3" * 32, "4" * 32

    def enrol(token: str, phone_key: str) -> tuple[int, dict[str, str]]:
        body = json.dumps({"token": token, "phone_key": phone_key})
        # 000 while the home is still booting; a phone just tries again
        _, out = phone.execute(f"{CURL} -w '\n%{{http_code}}' --json '{body}' https://signup.example.org/enrol")
        reply, code = out.rsplit("\n", 1)
        return int(code), json.loads(reply) if reply.startswith("{") else {}

    def enrol_until(status: int, token: str, phone_key: str, detail: str = "") -> dict[str, str]:
        reply: dict[str, str] = {}
        def answered(_last_try: bool) -> bool:
            nonlocal reply
            code, reply = enrol(token, phone_key)
            return code == status and detail in reply.get("detail", "")
        retry(answered, timeout_seconds=300)
        return reply

    def passwords() -> dict[str, str]:
        files = {"ntfy": "ntfy-phone-password", "matrix": "matrix/ada", "paperless": "paperless/ada", "paperless_token": "paperless/ada.token",
                 "radicale": "radicale/ada", "wger_token": "wger/ada.token"}
        return {app: home.succeed(f"cat /var/lib/otium/{file}").strip() for app, file in files.items()}

    def paperless_token(password: str) -> str:
        body = json.dumps({"username": "ada", "password": password})
        return json.loads(phone.succeed(f"{CURL} --json '{body}' https://paperless.example.org/api/token/")).get("token", "")

    def matrix_token(password: str) -> str:
        body = json.dumps({"type": "m.login.password", "identifier": {"type": "m.id.user", "user": "ada"}, "password": password})
        return json.loads(phone.succeed(f"{CURL} --json '{body}' {MATRIX}/login")).get("access_token", "")

    def tokens(login: dict[str, str]) -> dict[str, str]:
        return {"matrix": matrix_token(login["matrix"]), "paperless": paperless_token(login["paperless"])}

    def opens(login: dict[str, str], token: dict[str, str]) -> dict[str, str]:
        """Which status each service gives a phone that holds these."""
        tries = {
            "ntfy": f"-u phone:{login['ntfy']} 'https://ntfy.example.org/upCheck/json?poll=1'",
            "matrix": f"-H 'Authorization: Bearer {token['matrix']}' {MATRIX}/account/whoami",
            "paperless": f"-H 'Authorization: Token {token['paperless']}' https://paperless.example.org/api/documents/",
            "wger": f"-H 'Authorization: Token {login['wger_token']}' https://wger.example.org/api/v2/weightentry/",
            "radicale": f"-u ada:{login['radicale']} -X PROPFIND https://radicale.example.org/ada/calendar/",
        }
        return {app: phone.succeed(f"{CURL} -o /dev/null -w '%{{http_code}}' {what}") for app, what in tries.items()}

    def one_password() -> str:
        """The password that opens every app on a laptop."""
        password = home.succeed("cat /var/lib/otium/password").strip()
        assert re.fullmatch("[a-z]+(-[a-z]+){4,}", password), password  # a few of the words have a hyphen themselves
        assert {passwords()[app] for app in ["matrix", "paperless", "radicale"]} == {password}, passwords()
        body = json.dumps({"username": "ada", "password": password})
        reply = phone.succeed(f"{CURL} --json '{body}' https://wger.example.org/allauth/app/v1/auth/login")
        assert "access_token" in reply, reply
        return password

    DOCUMENTS = {"paperless": "", "paperless_token": ""}
    IN = {"ntfy": "200", "matrix": "200", "paperless": "200", "radicale": "207", "wger": "200"}
    # wger says 403 to a token it no longer knows, because it looks for a browser's sign-in first
    OUT = {"ntfy": "401", "matrix": "401", "paperless": "401", "radicale": "401", "wger": "403"}

    start_all()
    ${lan.ca}
    home.wait_for_unit("owner-accounts.service", timeout=600)
    SITES = ["ntfy.example.org/v1/health", "paperless.example.org/accounts/login/", "radicale.example.org/.web/",
             "matrix.example.org/_matrix/client/versions", "wger.example.org/api/v2/version/"]
    for site in SITES:
        phone.wait_until_succeeds(f"{CURL} --fail -o /dev/null https://{site}", timeout=120)
    sign_ins = enrol_until(200, TOKEN, FIRST)
    first = passwords()
    assert sign_ins == {
        "ntfy_url": "https://ntfy.example.org", "ntfy_user": "phone", "ntfy_password": first["ntfy"],
        "matrix_url": "https://matrix.example.org", "matrix_user": "ada", "matrix_password": first["matrix"],
        "paperless_url": "https://paperless.example.org", "paperless_token": first["paperless_token"],
        "radicale_url": "https://radicale.example.org", "radicale_user": "ada", "radicale_password": first["radicale"],
        "immich_url": "https://immich.example.org", "immich_user": "ada@example.org", "immich_password": one_password(),
        "vaultwarden_url": "https://vault.example.org", "vaultwarden_user": "ada@example.org", "vaultwarden_password": one_password(),
        "wger_url": "https://wger.example.org", "wger_token": first["wger_token"],
    }, sign_ins.keys()
    first_token = tokens(first)
    assert opens(first, first_token) == IN
    first_password = one_password()
    first_recovery = home.succeed("cat /var/lib/otium/matrix/ada.recovery")

    with subtest("a broken app holds the new phone back by name, and the old one is already out of the rest"):
        code, adb, start = home.succeed("otium-phone new-code").splitlines()
        assert f"domain:s:example.org --extra enrolToken:s:{code}'" in adb, adb
        # Reason: without the flag, a setup that's already open swallows the sign-in
        assert "am start --activity-clear-task -a run.otium.setup.PROVISION -n run.otium.setup/.MainActivity" in start, start
        home.succeed("systemctl stop docker-paperless.service")
        assert enrol(code, SECOND)[0] == 503
        enrol_until(503, code, SECOND, "documents")
        assert enrol(TOKEN, FIRST)[0] == 409
        phone.wait_until_succeeds(f"{CURL} --fail -o /dev/null https://{SITES[0]}", timeout=60)  # ntfy is just back from its restart
        out = opens(first, first_token)
        assert out | {"paperless": ""} == OUT | {"paperless": ""}, out

    with subtest("after a power cut it finishes, and only then the new phone gets its sign-ins"):
        halfway = passwords()
        home.crash()
        home.start()
        sign_ins = enrol_until(200, code, SECOND)
        second = passwords()
        assert (sign_ins["ntfy_password"], sign_ins["wger_token"]) == (second["ntfy"], second["wger_token"])
        # The ones done before the power cut weren't changed again
        assert second | DOCUMENTS == halfway | DOCUMENTS
        assert not set(second.values()) & set(first.values())
        for site in SITES:
            phone.wait_until_succeeds(f"{CURL} --fail -o /dev/null https://{site}", timeout=120)
        second_token = tokens(second)
        assert opens(first, first_token) == OUT
        assert opens(second, second_token) == IN
        assert one_password() != first_password
        # The chat's keys are locked with the new password, before a phone asks for them
        assert home.succeed("cat /var/lib/otium/matrix/ada.recovery") != first_recovery
        home.fail("test -e /var/lib/otium/matrix/ada.old")
        home.wait_until_succeeds("cmp /run/atlas /var/lib/otium/wger/ada.token", timeout=60)
        # The first phone had no password to replace, so the chat has this once. No phone was there when it came, and the new one reads it
        home.succeed("systemctl start owner-keys.service")  # or waits for the one that sign-up started
        told = home.succeed("set -a && . /run/otium/home.env && ${otium-chat}/bin/otium-chat read ada $(cat /var/lib/otium/matrix/otium.room) --keys /tmp/new-phone")
        assert told.count("Your home has a new password now") == 1, told

    with subtest("a lost phone is out of everything at once, before there's a new one"):
        print(home.succeed("otium-phone sign-out"))
        assert opens(second, second_token) == OUT
        assert set(tokens(second).values()) == {""}
        assert home.succeed("cat /var/lib/otium/vaultwarden/ada").strip() == one_password()
        enrol_until(409, code, SECOND)  # sign-up is just back from its restart

    with subtest("a new phone still gets in later, with the code off the page and no wait"):
        home.succeed("systemctl start code-page.service")
        phone.wait_until_succeeds(f"curl -sS --fail {PAGE}/code", timeout=30)
        found = json.loads(phone.succeed(f"curl -sS --fail {PAGE}/code"))
        assert (found["domain"], found["signs_out_phone"]) == ("example.org", False), found
        status, sign_ins = enrol(found["code"], THIRD)
        assert (status, sign_ins["ntfy_password"]) == (200, passwords()["ntfy"])

    with subtest("the page's own button signs a lost phone out too"):
        third = passwords()
        third_token = tokens(third)
        assert opens(third, third_token) == IN
        action = re.search(r'<form method="post" action="([^"]+)"', phone.succeed(f"curl -sS --fail {PAGE}/"))
        assert action, "no button"
        assert "Signing out" in phone.succeed(f"curl -sS --fail -L -d ''' '{PAGE}{action[1]}'")
        home.wait_until_fails("test -e /var/lib/signup/sign-out", timeout=120)
        assert opens(third, third_token) == OUT
        enrol_until(409, found["code"], THIRD)
        assert "No phone is signed in" in phone.succeed(f"curl -sS --fail {PAGE}/")
        assert home.succeed("systemctl list-units --failed --plain --no-legend") == ""

    with subtest("a home whose apps have different passwords gives its next phone one for all"):
        # An older release made them, and had begun a sign-out; an undone update left wger with one that nobody has
        home.succeed("rm /var/lib/otium/password /var/lib/otium/wger/ada", "mkdir /var/lib/otium/sign-out", "touch /var/lib/otium/sign-out/chat")
        home.succeed("systemctl restart owner-accounts.service", "systemctl restart signup.service")
        assert home.succeed("cat /var/lib/otium/password").strip() != passwords()["matrix"]
        fourth = enrol_until(200, home.succeed("otium-phone new-code").splitlines()[0], FOURTH)
        assert fourth["matrix_password"] == fourth["radicale_password"] == one_password()

    ${builtins.readFile ./sign-out-vault.py}
    with subtest("an app that comes late reaches sign-up, also while another is broken"):
        home.succeed("systemctl mask --runtime --now docker-paperless.service", "rm /var/lib/otium/wger/ada.token", "systemctl restart signup.service")
        home.fail("grep wger_token /run/signup/settings.json")
        home.execute("systemctl restart owner-accounts.service", timeout=400)
        home.wait_until_succeeds("grep wger_token /run/signup/settings.json", timeout=30)
        home.succeed("systemctl unmask --runtime docker-paperless.service", "systemctl start docker-paperless.service")

    ${builtins.readFile ./sign-out-links.py}
  '';
}
