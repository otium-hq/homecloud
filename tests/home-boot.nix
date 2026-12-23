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
      diskSize = 16384;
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
        machine.succeed("systemctl restart owner-accounts.service")  # every boot runs it again
        matrix: dict[str, object] = {"type": "m.login.password", "identifier": {"type": "m.id.user", "user": "ada"}, "password": password("matrix")}
        token = json.loads(sign_in(8008, "/_matrix/client/v3/login", matrix))["access_token"]
        profile = machine.succeed(f"curl -sS --fail -H 'Authorization: Bearer {token}' http://127.0.0.1:8008/_matrix/client/v3/profile/@ada:example.org")
        assert "Ada Lovelace" in profile, profile
        assert "token" in sign_in(8010, "/api/token/", {"username": "ada", "password": password("paperless")})
        machine.succeed(f"curl -sS --fail -u ada:{password('radicale')} -X PROPFIND http://127.0.0.1:5232/ada/calendar/")

    with subtest("nothing failed"):
        failed = machine.succeed("systemctl list-units --failed --plain --no-legend")
        assert failed == "", failed

    print(machine.succeed("df -h / /boot; du -xsh /nix/store /var/lib/docker /var/lib/containerd 2>/dev/null || true"))
  '';
}
