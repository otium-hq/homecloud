# What the updater tests share: a home that updates, the server it updates from, and the first steps.
{ pkgs, lib }:
let
  cfg = import ../cfg.nix;
  otium-chat = pkgs.callPackage ../chat/package.nix { };
  # Throwaway keys; the real ones never leave the build host
  keys = pkgs.runCommand "test-keys" { nativeBuildInputs = [ pkgs.nix pkgs.openssh ]; } ''
    mkdir $out
    ssh-keygen -q -t ed25519 -N "" -C "" -f $out/release
    NIX_STATE_DIR=$TMPDIR HOME=$TMPDIR nix-store --generate-binary-cache-key ota.test-1 $out/cache $out/cache.pub
  '';
  # Fresh from the shop: it doesn't know its owner yet
  unsigned = release: { nodes, ... }: {
    imports = [ ../server/agent-door.nix ../server/update.nix ../server/ntfy.nix ];
    systemd.services."agent-door@".environment.NOW = "1200"; # by day, whenever this test runs
    otium.release = release;
    otium.update = {
      reports = true;
      url = "http://${nodes.platform.networking.primaryIPAddress}";
      cacheKeys = [ (lib.trim (builtins.readFile "${keys}/cache.pub")) ];
      releaseKeys = [ (lib.trim (builtins.readFile "${keys}/release.pub")) ];
    };
    # Reason: this small drive would get a warning, one message more than the test counts on
    systemd.timers.backup-watch.enable = false;
    networking.hostName = lib.mkForce "home";
    boot.loader.systemd-boot.enable = true;
    boot.loader.efi.canTouchEfiVariables = true;
    nix.enable = true; # tests leave these two out
    system.switch.enable = true;
    virtualisation = { memorySize = 6144; cores = 4; diskSize = 61440; useBootLoader = true; useEFIBoot = true; fileSystems."/".autoResize = true; };
    boot.growPartition = true; # the test's disk starts as small as its files
  };
in
{
  home = release: {
    imports = [ (unsigned release) ];
    systemd.tmpfiles.rules = [ "C /boot/otium-home.json 0600 - - - ${pkgs.callPackage ./home.nix { }}" ];
  };
  inherit unsigned;

  # The files on ota.otium.run. nix-serve stands in for the cache that `nix copy` would upload
  platform = releases: {
    virtualisation.additionalPaths = map (node: node.system.build.toplevel) releases;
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
        # While /srv/damaged is there, no download arrives whole
        @damaged {
          path /nar/*
          file /damaged
        }
        handle @damaged {
          respond "not what was signed"
        }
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

  script = ''
    import json
    import shlex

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

    def agents_answer() -> None:  # /readyz says no while their chat has no connection
        home.wait_until_succeeds("curl -sS --fail http://127.0.0.1:${toString cfg.openclaw.port}/readyz", timeout=300)

    def sign_in() -> str:
        login = json.dumps({"type": "m.login.password", "identifier": {"type": "m.id.user", "user": "ada"},
                            "password": home.succeed("cat /var/lib/otium/matrix/ada").strip()})
        return json.loads(home.succeed(f"curl -sS --fail --json '{login}' {MATRIX}/login"))["access_token"]

    def chat(args: str, stdin: str = "") -> str:
        """otium-chat as the home runs it."""
        return home.succeed(f"set -a && . /run/otium/home.env && echo {shlex.quote(stdin)} | ${otium-chat}/bin/otium-chat {args}")

    def read(login: str, device: str = "/var/lib/otium-chat/ada") -> list[str]:
        """The owner's chat with this agent, or with the home itself (otium), oldest first. Every message has to open."""
        return [json.loads(line)["body"] for line in chat(f"read ada $(cat /var/lib/otium/matrix/{login}.room) --keys {device}").splitlines()]

    def reports() -> list[tuple[str, str]]:
        """What homes told us: the path, and the user agent."""
        lines = platform.succeed("jq -r '.request | [.uri, (.headers[\"User-Agent\"] // [\"none\"])[0]] | @tsv' /var/log/caddy/reports").splitlines()
        return [(path, agent) for path, agent in (line.split("\t") for line in lines) if path.startswith("/result/")]

    def front_door_closes(timeout: int) -> None:
        home.succeed("while systemctl -q is-active caddy.service; do sleep 0.1; done", timeout=timeout)

    platform.start()
    platform.wait_for_unit("caddy.service")
    platform.wait_for_unit("nix-serve.service")
    home.start(allow_reboot=True)
    home.wait_for_unit("owner-accounts.service", timeout=900)
    api("tags/", "--json '{\"name\": \"keep-me\"}'")
  '';
}
