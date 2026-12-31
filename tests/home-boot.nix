# The image a home gets, flashed with its values: on first boot, with no internet, every service starts. So nothing it
# needs is missing from the image.
home:
{ lib, pkgs, ... }:
let
  image = (pkgs.nixos home).config;
in
{
  name = "home-boot";

  nodes.machine = {
    imports = [ home ];
    # Reason: boot our own disk and boot loader, not the test driver's kernel and shared store
    virtualisation = {
      directBoot.enable = false;
      mountHostNixStore = false;
      useEFIBoot = true;
      useDefaultFilesystems = false;
      diskSize = 24576;
      memorySize = 6144;
      cores = 4;
      fileSystems = lib.mkForce (lib.genAttrs [ "/" "/boot" ] (mount: {
        inherit (image.fileSystems.${mount}) device fsType options autoResize;
      }));
    };
    system.switch.enable = true; # tests leave it out, but installing the image needs it
  };

  testScript = { nodes, ... }: ''
    import json
    import os
    import re
    import subprocess
    import tempfile

    flashed = tempfile.NamedTemporaryFile()
    subprocess.run([
        "cp", "--sparse=always", "${nodes.machine.system.build.image}/${nodes.machine.image.filePath}", flashed.name,
    ], check=True)
    # The boot partition starts 8M in
    subprocess.run([
        "${pkgs.mtools}/bin/mcopy", "-i", f"{flashed.name}@@8M", "${pkgs.callPackage ./home.nix { }}", "::otium-home.json",
    ], check=True)
    disk = tempfile.NamedTemporaryFile()
    subprocess.run([
        "${nodes.machine.virtualisation.qemu.package}/bin/qemu-img", "create", "-f", "qcow2", "-F", "raw",
        "-b", flashed.name, disk.name, "40G",
    ], check=True)
    os.environ["NIX_DISK_IMAGE"] = disk.name

    machine.wait_for_unit("multi-user.target", timeout=600)

    with subtest("every app answers"):
        for url in ["2586/v1/health", "8008/health", "8010/accounts/login/", "5232/.web/", "18789/readyz"]:
            machine.wait_until_succeeds(f"curl -sS --fail http://127.0.0.1:{url}", timeout=300)
        machine.wait_for_open_port(${toString (import ../cfg.nix).signup.port})

    with subtest("the owner can sign in to every app"):
        def password(app: str) -> str:
            return machine.succeed(f"cat /var/lib/otium/{app}/ada").strip()

        def sign_in(port: int, path: str, body: dict[str, object]) -> str:
            return machine.succeed(f"curl -sS --fail http://127.0.0.1:{port}{path} --json '{json.dumps(body)}'")

        machine.wait_for_unit("owner-accounts.service", timeout=300)
        machine.succeed("systemctl stop owner-accounts.service", "systemctl start owner-accounts.service")  # every boot runs it again
        # One broken app has it try again and again. Synapse takes only a few sign-ins, so the server keeps its own
        sign_ins = "journalctl -u docker-synapse.service | grep -c 'POST /_matrix/client/v3/login'"
        before = machine.succeed(sign_ins)
        for _ in range(3):
            machine.succeed("systemctl restart owner-accounts.service")
        assert machine.succeed(sign_ins) == before, before
        matrix: dict[str, object] = {"type": "m.login.password", "identifier": {"type": "m.id.user", "user": "ada"}, "password": password("matrix")}
        token = json.loads(sign_in(8008, "/_matrix/client/v3/login", matrix))["access_token"]
        profile = machine.succeed(f"curl -sS --fail -H 'Authorization: Bearer {token}' http://127.0.0.1:8008/_matrix/client/v3/profile/@ada:example.org")
        assert "Ada Lovelace" in profile, profile
        assert "token" in sign_in(8010, "/api/token/", {"username": "ada", "password": password("paperless")})
        machine.succeed(f"curl -sS --fail -u ada:{password('radicale')} -X PROPFIND http://127.0.0.1:5232/ada/calendar/")

    with subtest("chat is only reachable through Caddy, which refuses identity keys from the first sign-in on"):
        listening = machine.succeed("ss -Hltn 'sport = :8008'").split()
        assert listening[3] == "127.0.0.1:8008" and listening.count("LISTEN") == 1, listening
        # The image's own Caddy config, without the certificates it can't get offline
        machine.succeed(
            "DOMAIN=example.org ${lib.getExe pkgs.caddy} adapt --adapter caddyfile --config /etc/caddy/caddy_config | ${lib.getExe pkgs.jq} '"
            '.admin = {disabled: true} | del(.apps.tls) | .apps.http.servers |= map_values(.listen = ["127.0.0.1:8090"]'
            " | .automatic_https = {disable: true} | del(.tls_connection_policies))' > /tmp/caddy.json",
            "systemd-run --unit caddy-check ${lib.getExe pkgs.caddy} run --config /tmp/caddy.json",
        )
        machine.wait_for_open_port(8090)
        through = f"curl -sS -H 'Host: matrix.example.org' -H 'Authorization: Bearer {token}' http://127.0.0.1:8090/_matrix/client/v3"
        for path in ["keys/device_signing/upload", "room_keys/version"]:
            assert "keeps no encryption keys" in machine.succeed(f"{through}/{path} --json '{{}}'")
        assert "@ada:example.org" in machine.succeed(f"{through}/account/whoami")

    with subtest("every link on the start page opens an app, and the home has every file it asks for"):
        for language in ["en", "es"]:
            page = machine.succeed(f"curl -sS --fail -H 'Host: example.org' -H 'Accept-Language: {language}' http://127.0.0.1:8090")
            assert f'<html lang="{language}">' in page, page
            links = re.findall(r'(?:href|src|srcset)="([^"]+)"', page)
            assert "https://paperless.example.org" in links, links
            for link in links:
                url = link.replace("https:", "http:") if link.startswith("https:") else f"http://example.org/{link}"
                # Reason: Caddy answers 200 with nothing for a site it doesn't have
                machine.wait_until_succeeds(f"curl -sSL --fail -o /dev/null -w '%{{size_download}}' --connect-to ::127.0.0.1:8090 '{url}' | grep -vx 0", timeout=300)

    with subtest("nothing failed"):
        failed = machine.succeed("systemctl list-units --failed --plain --no-legend")
        assert failed == "", failed

    print(machine.succeed("df -h / /boot; du -xsh /nix/store /var/lib/docker /var/lib/containerd 2>/dev/null || true"))
  '';
}
