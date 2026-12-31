# The owner chats with Mercury in a browser at element.<domain>. The page asks nobody outside the
# home for anything.
{ pkgs, lib, ... }:
let
  lan = import ./lan.nix { inherit pkgs; sites = [ "element" "matrix" ]; };
  python = pkgs.python3.withPackages (packages: [ packages.playwright ]);
in
{
  name = "element";
  nodes = lan.nodes // {
    home = {
      imports = [ lan.nodes.home ../server/element.nix ];
      virtualisation = { memorySize = 3072; diskSize = 6144; cores = 2; };
    };
    phone = {
      imports = [ lan.nodes.phone ];
      virtualisation = { memorySize = 3072; cores = 4; };
      environment.variables.PLAYWRIGHT_BROWSERS_PATH = "${pkgs.playwright-driver.browsers-chromium}";
      fonts.enableDefaultPackages = true;
      environment.systemPackages = [ pkgs.nssTools ];
    };
  };

  testScript = ''
    import json
    import shlex
    from urllib.parse import quote

    CURL = "curl -sS --fail --cacert /tmp/ca.pem"
    CLIENT = "https://matrix.example.org/_matrix/client/v3"
    ACCOUNT = "DOMAIN=example.org ${lib.getExe (pkgs.callPackage ../server/matrix-account.nix { })}"

    def secret(user: str) -> str:
        return home.succeed(f"cat /var/lib/otium/matrix/{user}").strip()

    def browse(answer: str) -> list[str]:
        try:
            return json.loads(phone.succeed(
                f"${lib.getExe python} ${./element-browser.py} {secret('ada')} {answer} 2>/tmp/browser.log", timeout=300
            ))
        finally:
            phone.execute("tail -40 /tmp/browser.log >&2")
            phone.copy_from_machine(f"/tmp/element-{answer}.png")

    start_all()
    ${lan.ca}
    phone.wait_until_succeeds(f"{CURL} https://matrix.example.org/_matrix/client/versions", timeout=240)
    phone.succeed("mkdir -p ~/.pki/nssdb && certutil -d sql:$HOME/.pki/nssdb -N --empty-password && certutil -d sql:$HOME/.pki/nssdb -A -t C,, -n test -i /tmp/ca.pem")
    home.succeed(f"{ACCOUNT} create ada Ada && {ACCOUNT} create mercury Mercury && {ACCOUNT} chat mercury ada")
    room = home.succeed("cat /var/lib/otium/matrix/mercury.room").strip()
    login = {"type": "m.login.password", "identifier": {"type": "m.id.user", "user": "mercury"}, "password": secret("mercury")}
    token = json.loads(phone.succeed(f"{CURL} --json {shlex.quote(json.dumps(login))} {CLIENT}/login"))["access_token"]
    AS_MERCURY = f"{CURL} -H 'Authorization: Bearer {token}'"
    phone.succeed(f"{AS_MERCURY} -X PUT --json '{json.dumps({'msgtype': 'm.text', 'body': 'Good morning, Ada'})}' {CLIENT}/rooms/{quote(room)}/send/m.room.message/1")

    with subtest("the owner signs in, reads Mercury and answers, and only the home hears of it"):
        asked = browse("first-browser")
        said = phone.succeed(f"{AS_MERCURY} '{CLIENT}/rooms/{quote(room)}/messages?dir=b'")
        assert "first-browser" in said, said
        assert set(asked) <= {"element.example.org", "matrix.example.org", "example.org"}, asked

    with subtest("an update reaches the browser, and nobody can put the page inside theirs"):
        head = phone.succeed(f"{CURL} -I https://element.example.org/").lower()
        assert "cache-control: no-cache" in head and "x-frame-options: sameorigin" in head and "frame-ancestors 'self'" in head, head
        settings = json.loads(phone.succeed(f"{CURL} https://element.example.org/config.json"))
        assert settings["default_server_config"]["m.homeserver"]["base_url"] == "https://matrix.example.org", settings
  '';
}
