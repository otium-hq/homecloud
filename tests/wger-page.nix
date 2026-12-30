# The owner uses wger in a browser, in English and in Spanish: every page in the menu opens, asks nobody outside the home
# for anything, and they're still signed in after the home restarts.
{ pkgs, lib, ... }:
let
  lan = import ./lan.nix { inherit pkgs; sites = [ "wger" ]; };
  python = pkgs.python3.withPackages (packages: [ packages.playwright ]);
in
{
  name = "wger-page";
  nodes = lan.nodes // {
    home = {
      imports = [ lan.nodes.home ../server/wger-food.nix ];
      virtualisation = { memorySize = 3072; diskSize = 10240; cores = 3; };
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
    ACCOUNT = "TZ=America/Chicago ${lib.getExe (pkgs.callPackage ../server/wger-account.nix { })}"
    READY = f"{CURL} -o /dev/null https://wger.example.org/api/v2/version/"
    PASSWORD = "correct-horse-battery-staple-paper"

    def browse(language: str, password: str = "") -> dict:
        try:
            return json.loads(phone.succeed(f"${lib.getExe python} ${./wger-browser.py} {language} {password} 2>/tmp/browser.log", timeout=600))
        finally:
            phone.execute("tail -40 /tmp/browser.log >&2")

    start_all()
    ${lan.ca}
    phone.wait_until_succeeds(READY, timeout=600)
    phone.succeed("mkdir -p ~/.pki/nssdb && certutil -d sql:$HOME/.pki/nssdb -N --empty-password && certutil -d sql:$HOME/.pki/nssdb -A -t C,, -n test -i /tmp/ca.pem")
    home.succeed(f"echo {PASSWORD} | {ACCOUNT} create ada 'Ada Lovelace'")
    token = home.succeed("cat /var/lib/otium/wger/ada.token").strip()
    scale = {"device_id": "renpho-scale", "source": "ble", "recorded_at": "2026-12-16T12:00:00Z", "metrics": [{"key": "body_weight", "value": 81.4, "unit": "kg"}]}
    phone.succeed(f"{CURL} -H 'Authorization: Token {token}' --json '{json.dumps(scale)}' https://wger.example.org/api/v2/measurement/ingest/")
    home.wait_until_succeeds("test -s /var/lib/wger/foods-es -a -s /var/lib/wger/pictures", timeout=900)

    seen = {language: browse(language, PASSWORD) for language in ["en", "es"]}
    home.shutdown()
    home.start()
    phone.wait_until_succeeds(READY, timeout=300)
    seen |= {f"{language} later": browse(language) for language in ["en", "es"]}
    phone.succeed("cd /tmp && tar czf pictures.tgz wger-*.png")
    phone.copy_from_machine("/tmp/pictures.tgz")
    for name, found in seen.items():
        print("SEEN", name, json.dumps(found, ensure_ascii=False))

    weights = json.loads(phone.succeed(f"{CURL} -H 'Authorization: Token {token}' https://wger.example.org/api/v2/weightentry/"))["results"]
    assert [row["weight"] for row in weights].count("181.00") == 2, weights  # one from each browser, none twice or lost
    for name, found in seen.items():
        assert found["hosts"] == ["wger.example.org"], (name, found["hosts"])
        assert not found["broken"] and not found["errors"], (name, found["broken"], found["errors"])
        assert "login" not in found["url"], (name, found["url"])
  '';
}
