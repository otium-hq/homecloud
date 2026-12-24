# A home takes a new release by itself: signed by us, downloaded from a server that only hands out files, started at night,
# and closed to the outside until every app works. The owner's data is still there, also after a release that damages it or
# one that can't even start: then the home goes back by itself, says so once, and doesn't try that release again.
{ pkgs, lib, ... }:
let
  cfg = import ../cfg.nix;
  # Throwaway keys; the real ones never leave the build host
  keys = pkgs.runCommand "test-keys" { nativeBuildInputs = [ pkgs.nix pkgs.openssh ]; } ''
    mkdir $out
    ssh-keygen -q -t ed25519 -N "" -C "" -f $out/release
    NIX_STATE_DIR=$TMPDIR HOME=$TMPDIR nix-store --generate-binary-cache-key ota.test-1 $out/cache $out/cache.pub
  '';
  home = release: { nodes, ... }: {
    imports = [ ../server/update.nix ../server/ntfy.nix ];
    otium.release = release;
    otium.update = {
      reports = true;
      url = "http://${nodes.platform.networking.primaryIPAddress}";
      cacheKeys = [ (lib.trim (builtins.readFile "${keys}/cache.pub")) ];
      releaseKeys = [ (lib.trim (builtins.readFile "${keys}/release.pub")) ];
    };
    networking.hostName = lib.mkForce "home";
    systemd.tmpfiles.rules = [ "C /boot/otium-home.json 0600 - - - ${pkgs.callPackage ./home.nix { }}" ];
    boot.loader.systemd-boot.enable = true;
    boot.loader.efi.canTouchEfiVariables = true;
    nix.enable = true; # tests leave these two out
    system.switch.enable = true;
    virtualisation = { memorySize = 6144; cores = 4; diskSize = 40960; useBootLoader = true; useEFIBoot = true; fileSystems."/".autoResize = true; };
    boot.growPartition = true; # the test's disk starts as small as its files
  };
in
{
  name = "update";

  nodes = {
    home = home 1;
    # Only built, never started
    second = home 2;
    # It loses the owner's tags, as a bad upgrade of Paperless could, and then one app never answers
    damaging = {
      imports = [ (home 3) ];
      otium.update.patience = 240;
      systemd.services.docker-ntfy.enable = lib.mkForce false;
      systemd.services.bad-upgrade = {
        wantedBy = [ "multi-user.target" ];
        after = [ "owner-accounts.service" ];
        script = "${pkgs.util-linux}/bin/runuser -u postgres -- ${pkgs.postgresql}/bin/psql paperless -c 'delete from documents_tag'; echo gone > /var/lib/paperless/media/scan.pdf.new; mv /var/lib/paperless/media/scan.pdf.new /var/lib/paperless/media/scan.pdf; touch /var/lib/paperless/media/damaged";
      };
    };
    dead = {
      imports = [ (home 4) ];
      boot.initrd.systemd.services.crash = { wantedBy = [ "initrd.target" ]; script = "echo c > /proc/sysrq-trigger"; };
    };
    # The files on ota.otium.run. nix-serve stands in for the cache that `nix copy` would upload
    platform = { nodes, ... }: {
      virtualisation.additionalPaths = (map (node: node.system.build.toplevel) [ nodes.second nodes.damaging nodes.dead ]);
      environment.systemPackages = [ pkgs.jq ];
      nix.enable = true;
      networking.firewall.allowedTCPPorts = [ 80 ];
      services.nix-serve = { enable = true; package = pkgs.nix-serve-ng; secretKeyFile = "${keys}/cache"; };
      services.caddy = {
        enable = true;
        virtualHosts.":80".extraConfig = ''
          log {
            output file /var/log/caddy/reports
          }
          root * /srv
          @file path /release.json* /result/*
          handle @file {
            file_server
          }
          handle {
            reverse_proxy 127.0.0.1:5000
          }
        '';
      };
    };
  };

  testScript = { nodes, ... }: ''
    import json

    MATRIX = "http://127.0.0.1:${toString cfg.synapse.port}/_matrix/client/v3"
    PAPERLESS = "http://127.0.0.1:${toString cfg.paperless.port}/api"

    def publish(release: int, system: str) -> None:
        file = {"release": release, "system": system, "percent": 100, "stops": [], "expires": "2099-01-01"}
        platform.succeed(
            "mkdir -p /srv && rm -f /srv/release.json.sig", f"echo '{json.dumps(file)}' > /srv/release.json",
            "install -m 600 ${keys}/release /root/key && ssh-keygen -Y sign -f /root/key -n otium-release /srv/release.json",
        )

    def api(path: str, more: str = "") -> str:
        login = f"ada:{home.succeed('cat /var/lib/otium/paperless/ada').strip()}"
        return home.succeed(f"curl -sS --fail -u {login} {more} {PAPERLESS}/{path}")

    def release() -> str:
        return home.succeed("cat /etc/otium-release").strip()

    def agents_answer() -> None:
        home.wait_until_succeeds("curl -sS --fail http://127.0.0.1:${toString cfg.openclaw.port}/readyz", timeout=300)

    def install() -> None:
        # Reason: without a copy of every app's data there's no update, and the agents' app has to run to give one
        agents_answer()
        home.succeed("systemctl start --no-block update-install.service")

    def notices() -> list[str]:
        """Every message in the owner's chats, oldest first."""
        def ask(path: str) -> dict:
            return json.loads(home.succeed(f"curl -sS --fail -H 'Authorization: Bearer {token}' '{MATRIX}/{path}'"))
        events = [e for room in ask("joined_rooms")["joined_rooms"] for e in ask(f"rooms/{room}/messages?dir=f&limit=100")["chunk"]]
        return [e["content"]["body"] for e in events if e["type"] == "m.room.message"]

    def power_cut() -> None:
        home.crash()
        home.start(allow_reboot=True)

    platform.start()
    platform.wait_for_unit("caddy.service")
    platform.wait_for_unit("nix-serve.service")
    home.start(allow_reboot=True)
    home.wait_for_unit("owner-accounts.service", timeout=900)
    api("tags/", "--json '{\"name\": \"keep-me\"}'")
    home.succeed("echo scan > /var/lib/paperless/media/scan.pdf", "sync")  # an older scan, not one from seconds before the cut

    with subtest("it finds the new release and gets it, and nothing changes yet"):
        publish(2, "${nodes.second.system.build.toplevel}")
        home.fail("nix-store --check-validity ${nodes.second.system.build.toplevel}")
        home.succeed("systemctl start update-download.service")
        home.succeed("nix-store --check-validity ${nodes.second.system.build.toplevel}")
        assert release() == "1", release()

    with subtest("when an app gives no copy of its data nothing changes, and after seven nights the owner hears why, once"):
        login = json.dumps({"type": "m.login.password", "identifier": {"type": "m.id.user", "user": "ada"},
                            "password": home.succeed("cat /var/lib/otium/matrix/ada").strip()})
        token = json.loads(home.succeed(f"curl -sS --fail --json '{login}' {MATRIX}/login"))["access_token"]
        home.succeed("systemctl stop docker-openclaw.service")
        for night in range(1, 9):
            home.fail("systemctl reset-failed update-install.service; systemctl start update-install.service")
            told = notices()
            assert len(told) == (night >= 7), (night, told)
        assert "7 nights" in told[0] and "agents" in told[0], told
        assert release() == "1", release()
        home.wait_for_unit("caddy.service")
        home.succeed("systemctl start docker-openclaw.service")

    with subtest("at night it starts in the new release, with the owner's data"):
        install()
        home.succeed("while systemctl -q is-active caddy.service; do sleep 0.1; done", timeout=60)  # then the copy starts
        power_cut()  # while the data is being copied: still the old release, and open to the outside
        home.wait_for_unit("caddy.service", timeout=900)
        home.wait_for_unit("owner-accounts.service", timeout=900)
        assert release() == "1", release()
        install()
        home.connected = False
        home.wait_until_succeeds("grep -x 2 /etc/otium-release", timeout=600)
        home.wait_until_succeeds("systemctl show -P ActiveState update-check.service | grep activating", timeout=300)
        power_cut()  # in the new release, before it's known to work: it goes on there
        home.wait_until_succeeds("grep -x 2 /etc/otium-release && test ! -e /var/lib/otium-update/trying", timeout=1200)
        assert "keep-me" in api("tags/")
        home.succeed("grep scan /var/lib/paperless/media/scan.pdf", "test ! -e /var/lib/otium-update/blocked")
        home.wait_for_unit("caddy.service")
        platform.wait_until_succeeds("grep /result/2/ok /var/log/caddy/reports", timeout=60)

    def goes_back(number: int, system: str, reason: str) -> None:
        publish(number, system)
        home.succeed("systemctl start update-download.service")
        install()
        home.connected = False
        # Reason: a restart in the middle of a command breaks the test's shell. So when the new release runs, keep still until
        # it's nearly out of patience, then wait for the next start
        if release() == str(number):
            home.succeed("sleep 150")
            home.connected = False
            home.succeed("until pgrep -f '[o]tium-put-back'; do sleep 0.1; done", timeout=120)
            power_cut()  # while the data is being put back: it starts over
        home.wait_until_succeeds(f"grep -x {number} /var/lib/otium-update/failed", timeout=600)
        home.wait_for_unit("owner-accounts.service", timeout=900)
        assert release() == "2", release()
        assert "keep-me" in api("tags/")
        home.succeed("grep scan /var/lib/paperless/media/scan.pdf", "test ! -e /var/lib/paperless/media/damaged")
        agents_answer()
        home.wait_for_unit("caddy.service")
        platform.wait_until_succeeds(f"grep /result/{number}/{reason} /var/log/caddy/reports", timeout=300)
        home.succeed("test ! -e /var/lib/otium-update/tell")  # the owner was told
        home.succeed("systemctl start update-download.service")
        home.fail("test -e /var/lib/otium-update/next")

    with subtest("a release that damages the documents is undone, documents and all"):
        goes_back(3, "${nodes.damaging.system.build.toplevel}", "ntfy")

    with subtest("so is one that can't start"):
        goes_back(4, "${nodes.dead.system.build.toplevel}", "start")
        # What we get to know: the release and what failed, and no word about which home
        reports = platform.succeed("jq -r '.request | [.uri, (.headers[\"User-Agent\"] // [\"none\"])[0]] | @tsv' /var/log/caddy/reports").splitlines()
        sent = [line.split("\t") for line in reports if "/result/" in line]
        assert sent == [["/result/2/ok", "none"], ["/result/3/ntfy", "none"], ["/result/4/start", "none"]], sent
  '';
}
