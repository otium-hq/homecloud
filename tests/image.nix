# Flashes the real image file onto a bigger disk as the order station does, home's values included; boots it,
# updates it to a second generation and rolls it back.
# A reboot after each step proves the boot loader follows, not just the running system.
{ lib, pkgs, ... }:
let
  image = (pkgs.nixos ../server/image.nix).config;
in
{
  name = "image";

  nodes.machine = { config, ... }: {
    imports = [ ../server/image.nix ../server/values.nix ];

    # Reason: boot our own disk and boot loader, not the test driver's kernel and shared store
    virtualisation = {
      directBoot.enable = false;
      mountHostNixStore = false;
      useEFIBoot = true;
      useDefaultFilesystems = false;
      diskSize = 4096;
      fileSystems = lib.mkForce (lib.genAttrs [ "/" "/boot" ] (mount: {
        inherit (image.fileSystems.${mount}) device fsType options autoResize;
      }));
    };
    system.switch.enable = true;

    # The update: the same system plus one file
    specialisation.next.configuration.environment.etc."next-release".text = "next";
  };

  testScript = { nodes, ... }: ''
    import os
    import subprocess
    import tempfile

    PROFILE = "/nix/var/nix/profiles/system"
    LIMIT = ${toString nodes.machine.boot.loader.systemd-boot.configurationLimit}
    SWITCH = f"{PROFILE}/bin/switch-to-configuration switch"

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
        "-b", flashed.name, disk.name, "8G",
    ], check=True)
    os.environ["NIX_DISK_IMAGE"] = disk.name

    def reboot():
        machine.shutdown()
        machine.start()
        machine.wait_for_unit("multi-user.target")

    with subtest("it boots and fills the disk"):
        machine.wait_for_unit("multi-user.target")
        size = int(machine.succeed("df --output=size -BM / | tail -1").strip().rstrip("M"))
        assert size > 6000, f"root is {size}M on an 8G disk"
        boot = int(machine.succeed("df --output=size -BM /boot | tail -1").strip().rstrip("M"))
        assert boot > 900, f"the boot partition is {boot}M"
        # Reason: the VM can't use the Framework Desktop's devices, so check its Ethernet's and GPU's firmware is there
        machine.succeed("ls /run/current-system/firmware/rtl_nic/rtl8126a-3.fw*")
        machine.succeed("ls /run/current-system/firmware/amdgpu/gc_11_5_1_pfp.bin*")
        machine.fail("test -e /etc/next-release")

    with subtest("it takes the home's values off the boot partition, which only root can open"):
        machine.wait_for_unit("home-values.service")
        with open("${pkgs.callPackage ./home.nix { }}") as home:
            assert machine.succeed("cat /var/lib/otium/home.json") == home.read()
        machine.fail("test -e /boot/otium-home.json")
        assert machine.succeed("stat -c %a /boot").strip() == "700"

    with subtest("an update past the generation cap survives a reboot"):
        old = machine.succeed("readlink -f /run/current-system").strip()
        new = machine.succeed(f"readlink -f {old}/specialisation/next").strip()
        for _ in range(LIMIT):
            machine.succeed(f"nix-env -p {PROFILE} --set {old}", f"nix-env -p {PROFILE} --set {new}")
        machine.succeed(SWITCH)
        kept = machine.succeed("grep -oh 'Generation [0-9]*' /boot/loader/entries/*.conf | sort -u").splitlines()
        assert len(kept) == LIMIT, f"the boot menu keeps {kept}"
        machine.succeed("test -e /etc/next-release")
        reboot()
        machine.succeed("test -e /etc/next-release")

    with subtest("a rollback survives a reboot"):
        machine.succeed(f"nix-env -p {PROFILE} --rollback", SWITCH)
        machine.fail("test -e /etc/next-release")
        reboot()
        machine.fail("test -e /etc/next-release")
  '';
}
