# The owner sets up the backup and brings a home back with nothing but the power button and the page it opens. Nobody else
# on the server may ask for either, and no key ends up in a log.
{ pkgs, lib, ... }:
let
  cfg = import ../cfg.nix;
  server = { nodes, ... }: {
    imports = [ ../server/backup-door.nix ../server/sign-out.nix ];
    otium.lanInterface = "eth1";
    otium.openclaw.model = { baseUrl = "http://${nodes.storage.networking.primaryIPAddress}:9000/v1"; name = "test-model"; contextTokens = 32000; };
    virtualisation = { memorySize = 6144; cores = 4; diskSize = 30720; };
    environment.systemPackages = [ pkgs.socat ];
  };
in
{
  name = "backup-page";

  nodes = {
    home = {
      imports = [ server ];
      systemd.tmpfiles.rules = [ "C /boot/otium-home.json 0600 - - - ${pkgs.callPackage ./home.nix { }}" ];
    };
    bare = server; # no home yet
    # A storage service, and the owner's laptop
    storage = {
      networking.firewall.allowedTCPPorts = [ 9001 ];
      environment.systemPackages = [ pkgs.librsvg pkgs.restic pkgs.zbar ];
      systemd.services.s3 = {
        wantedBy = [ "multi-user.target" ];
        serviceConfig = { StateDirectory = "s3/homes"; ExecStart = "${lib.getExe pkgs.rclone} serve s3 --addr :9001 --auth-key key-id,key-secret /var/lib/s3"; };
      };
    };
  };

  testScript = { nodes, ... }: ''
    import json
    import re
    import shlex
    from html import unescape

    def ask(server: "QemuMachine", user: str, words: str) -> str:
        return server.execute(f"echo {shlex.quote(words)} | runuser -u {user} -- socat -t 60 - UNIX-CONNECT:/run/backup-door/page 2>&1")[1]

    class Page:
        """The page in the laptop's browser, after a press of the button."""

        def __init__(self, server: "QemuMachine", address: str) -> None:
            self.url = f"http://{address}:${toString cfg.signup.codePort}/backup"
            server.send_monitor_command("system_powerdown")
            self.code = re.findall('name="code" value="(.+?)"', storage.wait_until_succeeds(f"curl -sS --fail {self.url}", timeout=30))[0]

        def post(self, path: str, **fields: str) -> str:
            typed = " ".join(f"--data-urlencode {shlex.quote(f'{name}={value}')}" for name, value in ({"code": self.code} | fields).items())
            return unescape(storage.succeed(f"curl -sS --fail {self.url}/{path} {typed}", timeout=300))

    ${builtins.readFile ./flip.py}
    def no_secrets(server: "QemuMachine") -> None:
        for secret in ["key-secret", password]:
            server.fail(f"journalctl -o cat | grep -F {secret}")

    storage.start()
    home.start()
    storage.wait_for_open_port(9001)
    home.wait_for_unit("owner-accounts.service", timeout=600)
    home.wait_until_succeeds("curl -sf http://127.0.0.1:${toString cfg.openclaw.port}/readyz", timeout=300)

    with subtest("sign-up, which answers the internet, can't open the socket; the page can, but gets no keys before a press"):
        refused = ask(home, "signup", "status")
        assert "Permission denied" in refused, refused
        assert "no backup is set up" in ask(home, "code-page", "status")
        for words in ["sheet", "use drive", "use s3", "restore"]:
            answer = ask(home, "code-page", words)
            assert "press the power button" in answer, answer

    with subtest("sign-up can't get there through the page either"):
        lan = "${nodes.home.networking.primaryIPAddress}"
        page = Page(home, lan)
        for way in [f"http://{lan}", "http://127.0.0.1", f"--interface {lan} http://127.0.0.1", f"--interface 127.0.0.1 http://{lan}"]:
            home.fail(f"runuser -u signup -- curl -sS --max-time 4 {way}:${toString cfg.signup.codePort}/backup")

    with subtest("a wrong key gets a plain answer, and the rest stays typed"):
        answer = page.post("use", endpoint="http://storage:9001", bucket="homes", key_id="key-id", secret="wrong")
        assert "The storage service refused the key" in answer and 'value="homes"' in answer, answer

    with subtest("the right key, pasted with a line break, gives a sheet whose picture says the same"):
        answer = page.post("use", endpoint="http://storage:9001", bucket="homes", key_id="key-id", secret="key-secret\n")
        sheet = home.succeed("otium-backup sheet").strip()
        password = sheet.split("RESTIC_PASSWORD=")[1].split()[0]
        printed = "\n".join(re.findall("<code>(.+?)</code>", answer))
        assert "".join(printed.split()) == "".join(sheet.split()) != "", printed
        storage.succeed(f"echo {shlex.quote(re.findall('<svg.+?</svg>', answer, re.S)[0])} > /tmp/qr.svg")
        scanned = storage.succeed("rsvg-convert -b white --page-width 900 --page-height 900 /tmp/qr.svg -o /tmp/qr.png && zbarimg -q --raw /tmp/qr.png").strip()
        assert scanned == sheet, scanned
        home.wait_until_succeeds("otium-backup status", timeout=300)
        spanish = unescape(storage.succeed(f"curl -sS --fail -H 'Accept-Language: es-US,es;q=0.9' {page.url}"))
        assert "Última copia: 20" in spanish and "Hoja de recuperación" in spanish, spanish
        no_secrets(home)

    with subtest("its owner starts the restore while the old server is still deleting copies"):
        home.crash()
        # The laptop plays the old server's last run, frozen halfway: it moves what's still needed to new packs, and
        # deletes the old ones at the end
        storage.succeed(f"cat > /tmp/sheet <<'E'\n{sheet}\nE")
        storage.succeed("set -a; . /tmp/sheet; HOME=/root; mkdir /tmp/kept /tmp/gone; for d in kept gone; do for i in 1 2 3 4; do"
                        " head -c 200K /dev/urandom > /tmp/$d/$i; done; done; restic backup --tag gone /tmp/kept /tmp/gone"
                        " && restic backup /tmp/kept && restic forget --tag gone --unsafe-allow-remove-all")
        storage.succeed("systemd-run --unit old-server -p EnvironmentFile=/tmp/sheet -E HOME=/root"
                        " ${lib.getExe pkgs.restic} prune --max-unused 0 --limit-download 50")
        storage.wait_until_succeeds("journalctl -o cat -u old-server | grep 'repacking packs'", timeout=60)
        storage.succeed("systemctl kill -s STOP old-server")

    with subtest("a new server without a home brings it back from what was printed"):
        bare.start()
        bare.wait_for_unit("acpid.service", timeout=300)
        bare.wait_for_unit("backup-door.socket")
        page = Page(bare, "${nodes.bare.networking.primaryIPAddress}")
        answer = page.post("restore", sheet=printed.replace("RESTIC_PASSWORD=", "RESTIC_PASSWORD=x"))
        assert "The password doesn't open that backup" in answer, answer
        flip("/var/lib/otium-copy/otium/home.json")
        answer = page.post("restore", sheet=printed)
        assert "coming back" in answer, answer
        stopped = storage.wait_until_succeeds(f"curl -sS --fail {page.url} | grep -A 20 'Reason: part of the backup is damaged'", timeout=120)
        assert '<textarea name="sheet"' in stopped, stopped  # with no form there'd be no way on
        flip("/var/lib/otium-copy/otium/home.json")
        answer = page.post("restore", sheet=printed)
        assert "coming back" in answer, answer
        storage.wait_until_succeeds(f"curl -sS --fail {page.url} | grep -i 'your home is back'", timeout=500)
        bare.wait_for_unit("owner-accounts.service", timeout=600)
        assert bare.succeed("systemctl list-units --failed --plain --no-legend") == ""
        no_secrets(bare)

    with subtest("the old server finishes deleting, and the backup is still whole"):
        bare.succeed("otium-backup now", timeout=600)
        storage.succeed("systemctl is-active old-server", "systemctl kill -s CONT old-server")
        storage.wait_until_fails("systemctl is-active old-server", timeout=120)
        storage.succeed("journalctl -o cat -u old-server | grep 'removing .* old packs'")
        storage.succeed("set -a; . /tmp/sheet; HOME=/root restic check --read-data", timeout=300)
  '';
}
