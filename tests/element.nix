# The owner chats with Mercury in a browser at element.<domain>. The home's password signs them in and also opens their keys, so
# the browser reads what came before. The page asks nobody outside the home for anything.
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

    CURL = "curl -sS --fail --cacert /tmp/ca.pem"
    ACCOUNT = "DOMAIN=example.org ${lib.getExe (pkgs.callPackage ../server/matrix-account.nix { })}"
    CHAT = "DOMAIN=example.org ${pkgs.callPackage ../chat/package.nix { }}/bin/otium-chat"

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
    for words in ["create ada Ada", "keys ada", "create mercury Mercury", "own-keys mercury", "chat mercury ada", "encrypt mercury"]:
        home.succeed(f"{ACCOUNT} {words}")
    home.succeed(f"echo 'Good morning, Ada' | {ACCOUNT} say mercury", f"{ACCOUNT} keys ada")  # the home puts that key in the backup

    with subtest("the owner signs in, reads what Mercury wrote before, and answers, and only the home hears of it"):
        asked = browse("first-browser")
        said = home.succeed(f"{CHAT} read mercury $(cat /var/lib/otium/matrix/mercury.room) --keys /var/lib/otium-chat/mercury")
        assert "first-browser" in said, said
        assert set(asked) <= {"element.example.org", "matrix.example.org", "example.org"}, asked

    with subtest("an update reaches the browser, and nobody can put the page inside theirs"):
        head = phone.succeed(f"{CURL} -I https://element.example.org/").lower()
        assert "cache-control: no-cache" in head and "x-frame-options: sameorigin" in head and "frame-ancestors 'self'" in head, head
        settings = json.loads(phone.succeed(f"{CURL} https://element.example.org/config.json"))
        assert settings["default_server_config"]["m.homeserver"]["base_url"] == "https://matrix.example.org", settings
  '';
}
