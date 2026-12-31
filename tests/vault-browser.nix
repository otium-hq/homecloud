# Mercury's browser fills in the logins that the owner keeps in the vault, and nobody ever signs it in: not at first, not
# after a new password, not after a restart.
{ lib, pkgs, ... }:
let
  cfg = import ../cfg.nix;
  lan = import ./lan.nix { inherit pkgs; sites = [ "vault" ]; };
  # Two websites, and in each a page to order on
  sites = pkgs.runCommand "sites" { } ''
    mkdir $out
    echo '<h1>Shop</h1><form><input aria-label="Name" name="username" autocomplete="username"><input aria-label="Password" name="password" type="password"></form>' > $out/index.html
    echo '<h1>Order</h1><label>Note <input name="note"></label>' > $out/order.html
  '';
  bakery = "192.168.1.77";
in
{
  name = "vault-browser";

  nodes = lan.nodes // {
    home = { nodes, ... }: {
      imports = [ lan.nodes.home ../server/vault-extension.nix ];
      environment.systemPackages = [ (pkgs.callPackage ../server/vaultwarden-account.nix { }) ];
      otium.openclaw.settings.browser.ssrfPolicy.allowedHostnames = [ nodes.phone.networking.primaryIPAddress bakery ]; # the only websites there are
      # The certificates here are made up: Chromium takes any, beside the arguments the home gives it, and curl gets their CA
      systemd.services.docker-openclaw.serviceConfig.ExecStartPre = lib.mkAfter [ (pkgs.writeShellScript "any-certificate" ''
        set -e
        cd /var/lib/openclaw/state
        ${lib.getExe pkgs.jq} '.browser.extraArgs += ["--ignore-certificate-errors"]' openclaw.json > /run/openclaw.json
        cat /run/openclaw.json > openclaw.json
      '') ];
      virtualisation.oci-containers.containers.openclaw = { volumes = [ "/var/lib/trusted:/trusted:ro" ]; environment.CURL_CA_BUNDLE = "/trusted/ca.pem"; };
      virtualisation = { memorySize = 6144; cores = 4; diskSize = 30720; };
    };
    phone = {
      imports = [ lan.nodes.phone ];
      networking.firewall.allowedTCPPorts = [ 9002 ];
      systemd.services.shop = { wantedBy = [ "multi-user.target" ]; serviceConfig.ExecStart = "${pkgs.python3}/bin/python3 -m http.server 9002 -d ${sites}"; };
      networking.interfaces.eth1.ipv4.addresses = [ { address = bakery; prefixLength = 24; } ];
      environment.systemPackages = [ pkgs.bitwarden-cli pkgs.jq ];
      environment.variables.NODE_EXTRA_CA_CERTS = "/tmp/ca.pem";
      virtualisation.memorySize = 2048;
    };
  };

  testScript = { nodes, ... }: ''
    import json
    import re

    SAVED = "/var/lib/otium/vaultwarden"
    SHOP = "http://${nodes.phone.networking.primaryIPAddress}:9002/"
    OPENCLAW = "docker exec openclaw node dist/index.js browser"
    CHROMIUM = "docker exec openclaw curl -sSf http://127.0.0.1:18800"
    BAKERY = "http://${bakery}:9002/"


    def account(command: str, password: str = "") -> None:
        """As owner-accounts.service and the sign-out run it"""
        home.succeed(f"set -a; . /run/otium/home.env; otium-vaultwarden-account {command} <<< '{password}'", timeout=120)


    def save(site: str, name: str) -> None:
        """The owner does, on their phone"""
        login = json.dumps({"name": name, "type": 1, "login": {"username": name, "password": "kept secret", "uris": [{"uri": site}]}})
        phone.succeed(f"bw get template item --session '{key}' | jq --argjson new '{login}' '. + $new' | bw encode | bw create item --session '{key}'", timeout=60)


    def ready() -> None:
        home.wait_until_succeeds(f"systemctl start vault-browser.service && cmp {SAVED}/ada {SAVED}/in-browser", timeout=900)


    def fills(site: str, name: str) -> None:
        """Bitwarden fills a page only while it loads, so it's opened once: whatever comes too late for that is a page that
        Mercury finds empty"""
        home.succeed(f"{OPENCLAW} open {site}", timeout=180)
        home.wait_until_succeeds(f"{OPENCLAW} snapshot | grep {name}", timeout=30)
        assert "kept secret" not in home.succeed(f"{OPENCLAW} snapshot") # Mercury's chat would have it


    start_all()
    ${lan.ca}
    ${builtins.replaceStrings [ "phone." ] [ "home." ] lan.ca}
    home.wait_until_succeeds("curl -sS --fail http://127.0.0.1:${toString cfg.vaultwarden.port}/alive", timeout=600)
    home.succeed("install -D -m 644 /tmp/ca.pem /var/lib/trusted/ca.pem")

    with subtest("a login that the owner saves on a phone while OpenClaw is off is filled on the first page after that"):
        account("create ada 'Ada Lovelace'", "one two three")
        ready()
        phone.succeed("bw config server https://vault.example.org")
        key = phone.succeed("bw login ada@example.org 'one two three' --raw --nointeraction", timeout=60).strip()
        home.succeed("systemctl stop docker-openclaw.service")
        save(SHOP, "ada-at-the-shop")
        home.succeed("systemctl start docker-openclaw.service", timeout=300)
        ready()
        fills(SHOP, "ada-at-the-shop")
        signed_in = home.succeed(f"stat -c %y {SAVED}/in-browser")
        ready()
        assert signed_in == home.succeed(f"stat -c %y {SAVED}/in-browser")  # it's signed in already, so nobody touches it

    with subtest("one that they save while the browser runs is there by itself"):
        home.succeed("systemctl stop vault-browser.timer")
        save(BAKERY, "ada-at-the-bakery")
        # Reason: nothing says when it has arrived, so here the page is opened again and again
        home.wait_until_succeeds(f"{OPENCLAW} open {BAKERY} && {OPENCLAW} snapshot | grep ada-at-the-bakery", timeout=60)

    with subtest("the name it gives itself is that of the image's Chromium"):
        chromium = json.loads(home.succeed(f"{CHROMIUM}/json/version"))["Browser"].split(".")[0]
        assert chromium.startswith("Chrome/")
        home.succeed(f"grep -F '{chromium}.0.0.0 Safari' /var/lib/openclaw/openclaw.json")

    with subtest("the home's next password doesn't disturb Mercury, who is filling in a form"):
        home.succeed(f"{OPENCLAW} open {SHOP}order.html")
        field = re.search(r'textbox "Note".*?\[ref=(\w+)\]', home.succeed(f"{OPENCLAW} snapshot"))
        assert field, "no form"
        home.succeed(f"{OPENCLAW} type {field[1]} 'half a sent'")
        home.succeed(f"echo 'four five six' > {SAVED}/ada.new")
        account("new-password ada")
        ready()
        assert "half a sent" in home.succeed(f"{OPENCLAW} snapshot")
        fills(SHOP, "ada-at-the-shop")

    with subtest("a browser that crashed comes back"):
        home.succeed("docker exec openclaw pkill -9 -f remote-debugging-port")
        home.wait_until_fails(f"{CHROMIUM}/json/version")
        ready()
        fills(SHOP, "ada-at-the-shop")

    with subtest("and after a restart"):
        home.shutdown()
        home.start()
        home.wait_until_succeeds("curl -sS --fail http://127.0.0.1:${toString cfg.vaultwarden.port}/alive", timeout=600)
        account("create ada 'Ada Lovelace'", "four five six") # as every start does
        ready()
        fills(SHOP, "ada-at-the-shop")

    with subtest("a sign-in that goes wrong halfway says why, without the password"):
        # Here it types into something that takes no text
        home.succeed("sed 's/page.getByLabel(\"Master password\").first()/page.locator(\"body\")/' ${../server/vault-signin.mjs} > /tmp/wrong.mjs")
        extension = home.succeed("docker exec openclaw ls /usr/share/chromium/extensions").strip().removesuffix(".json")
        given = json.dumps({"id": extension, "vault": "https://vault.example.org", "user": "ada", "email": "ada@example.org", "password": "four five six", "again": True})
        said = home.fail(f"echo '{given}' | docker exec -i openclaw node --input-type=module -e \"$(cat /tmp/wrong.mjs)\" 2>&1", timeout=300)
        assert "Element is not an <input>" in said and "(the password)" in said and "four five six" not in said, said
  '';
}
