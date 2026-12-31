# A backup drive that comes and goes: plugging it in backs up, pulling it out or cutting the power breaks nothing, and
# the owner hears once when backups stop, when they work again, and when one is damaged. Also when the server's own drive
# is nearly full. A new server gets the home back from the drive, photos included.
{ pkgs, ... }:
let
  cfg = import ../cfg.nix;
  server = {
    imports = [ ../server/backup.nix ../server/sign-out.nix ];
    environment.systemPackages = [ pkgs.exfatprogs pkgs.restic ];
    virtualisation = { memorySize = 6144; cores = 4; diskSize = 61440; qemu.options = [ "-device qemu-xhci" ]; };
  };
in
{
  name = "backup-drive";
  nodes.home = {
    imports = [ server ];
    systemd.tmpfiles.rules = [ "C /boot/otium-home.json 0600 - - - ${pkgs.callPackage ./home.nix { }}" ];
  };
  nodes.new = server;

  testScript = ''
    import json
    import shutil

    MATRIX = "http://127.0.0.1:${toString cfg.synapse.port}/_matrix/client/v3"
    BACKUP = "restic-backups-home.service"
    STICK = home.state_dir / "stick.img"
    with open(STICK, "wb") as image:
        image.truncate(4 << 30)

    def plug_in(where=home, stick=STICK) -> None:
        where.send_monitor_command(f"drive_add 0 if=none,id=stick,format=raw,file={stick}")
        where.send_monitor_command("device_add usb-storage,id=stick,drive=stick")
        where.wait_until_succeeds("test -b /dev/sda", timeout=30)

    def pull_out() -> None:
        home.send_monitor_command("device_del stick")
        home.wait_until_fails("test -b /dev/sda", timeout=30)

    def idle() -> None:
        home.wait_until_succeeds(f"systemctl show -P ActiveState {BACKUP} | grep -qE 'inactive|failed'", timeout=300)

    def last_good() -> str:
        return home.succeed("stat -c %Y /var/lib/otium-backup/last-good 2>/dev/null || echo never").strip()

    def notices() -> list[str]:
        """Every message in the owner's chats, oldest first."""
        # Reason: systemd refuses a sixth start within ten seconds, and this asks faster than any home
        home.succeed("systemctl reset-failed backup-watch.service", "systemctl start backup-watch.service")
        def ask(path: str) -> dict:
            return json.loads(home.succeed(f"curl -sS --fail -H 'Authorization: Bearer {token}' '{MATRIX}/{path}'"))
        events = [e for room in ask("joined_rooms")["joined_rooms"] for e in ask(f"rooms/{room}/messages?dir=f&limit=100")["chunk"]]
        return [e["content"]["body"] for e in events if e["type"] == "m.room.message"]

    home.start()
    home.wait_for_unit("owner-accounts.service", timeout=900)
    home.wait_until_succeeds("curl -sf http://127.0.0.1:${toString cfg.openclaw.port}/readyz", timeout=300)

    login = json.dumps({"type": "m.login.password", "identifier": {"type": "m.id.user", "user": "ada"},
                        "password": home.succeed("cat /var/lib/otium/matrix/ada").strip()})
    token = json.loads(home.succeed(f"curl -sS --fail --json '{login}' {MATRIX}/login"))["access_token"]

    with subtest("a nearly full drive is told once, as soon as chat works, and again only after there was room; no backup needed"):
        assert notices() == []
        fill_up = "fallocate -l $(($(df --output=avail -B 1G / | tail -n 1) - 10))G /var/full"
        home.succeed(fill_up, "docker pause synapse")  # it hangs, which is worse than being down
        home.fail("systemctl start backup-watch.service", timeout=120)
        home.succeed("docker unpause synapse")
        assert len(notices()) == 1 and "almost full: 10 GB" in notices()[0], notices()
        home.succeed("rm /var/full", "sync")
        assert len(notices()) == 1, notices()
        home.succeed(fill_up)
        assert len(notices()) == 2 and "almost full" in notices()[1], notices()
        home.succeed("rm /var/full", "sync")

    with subtest("a home without a backup says so once, after a week"):
        home.succeed("touch -d '8 days ago' /var/lib/otium/home.json")
        assert len(notices()) == 3 and "has no backup" in notices()[2]

    with subtest("it needs a drive it can read, and formats nothing"):
        assert "no: no backup drive" in home.fail("otium-backup use drive 2>&1")
        plug_in()
        assert "no: no backup drive" in home.fail("otium-backup use drive 2>&1")
        home.succeed("echo ,,7 | sfdisk /dev/sda", "udevadm settle", "mkfs.exfat /dev/sda1", "mkdir -p /mnt", "mount /dev/sda1 /mnt", "echo beach > /mnt/photo.jpg", "umount /mnt")

    with subtest("it backs up next to what's on the drive, and leaves it ready to unplug"):
        answer = home.succeed("otium-backup use drive 2>&1") # the page reads both, and "yes:" has to come first
        assert answer.startswith("yes:"), answer
        assert "Photos: all backed up 20" in home.succeed("otium-backup now", timeout=600)
        home.fail("mountpoint /run/otium-drive")
        assert len(notices()) == 4 and "now goes to your USB drive" in notices()[3], notices()
        home.succeed("mount /dev/sda1 /mnt", "grep beach /mnt/photo.jpg", "test -d /mnt/otium-backup", "umount /mnt")

    with subtest("while it's away nothing fails, and after 30 days the owner hears it once"):
        pull_out()
        home.succeed("otium-backup now")
        home.succeed("touch -d '29 days ago' /var/lib/otium-backup/last-good")
        assert len(notices()) == 4
        home.succeed("touch -d '31 days ago' /var/lib/otium-backup/last-good")
        assert len(notices()) == 5 and "drive wasn't plugged in" in notices()[4], notices()

    with subtest("plugging it in backs up by itself, and the owner hears that too"):
        old = last_good()
        plug_in()
        home.wait_until_succeeds(f"test $(stat -c %Y /var/lib/otium-backup/last-good) -gt {old}", timeout=300)
        idle()
        assert len(notices()) == 6 and "backed up again" in notices()[5], notices()

    with subtest("pulled out halfway, it says why and finishes the next time"):
        home.succeed("dd if=/dev/urandom of=/var/lib/paperless/media/big bs=1M count=1500")
        home.succeed(f"systemctl start --no-block {BACKUP}")
        home.wait_until_succeeds("pgrep -f 'bin/restic backup'", timeout=120)
        home.succeed("otium-backup status || true", "mountpoint /run/otium-drive")  # asking doesn't take the drive away
        pull_out()
        home.wait_until_succeeds(f"systemctl show -P ActiveState {BACKUP} | grep -qE 'inactive|failed'", timeout=60)
        assert "no: its drive was unplugged halfway" in home.fail("otium-backup status 2>&1")
        old = last_good()
        plug_in()
        home.wait_until_succeeds(f"test $(stat -c %Y /var/lib/otium-backup/last-good) -gt {old}", timeout=300)
        idle()

    with subtest("a power cut in the middle doesn't stop the next one, not even while old copies are being deleted"):
        home.succeed("dd if=/dev/urandom of=/var/lib/paperless/media/big bs=1M count=1500")
        home.succeed(f"systemctl start --no-block {BACKUP}")
        home.wait_until_succeeds("pgrep -f 'bin/restic backup'", timeout=120)
        home.succeed("truncate -s 0 /var/cache/restic-backups-home/*/version", "sync")  # what a badly timed one leaves
        home.crash()
        home.start()
        home.wait_for_unit("owner-accounts.service", timeout=600)
        home.wait_until_succeeds("curl -sf http://127.0.0.1:${toString cfg.openclaw.port}/readyz", timeout=300)
        plug_in()
        idle()
        # check takes the same lock as deleting does
        home.succeed("mount /dev/sda1 /mnt")
        home.succeed("set -a; . /var/lib/otium-backup/sheet; systemd-run --unit slow -E RESTIC_PASSWORD -E HOME=/root"
                     " restic -r /mnt/otium-backup check --read-data --limit-download 1")
        home.wait_until_succeeds("ls /mnt/otium-backup/locks | grep .", timeout=60)
        home.succeed("systemctl kill -s KILL slow", "sleep 1", "ls /mnt/otium-backup/locks | grep .", "umount -l /mnt")
        home.succeed("echo beach > /var/lib/immich/data/upload/beach", "chown immich: /var/lib/immich/data/upload/beach")
        print(home.succeed("otium-backup now", timeout=600))
        sheet = home.succeed("otium-backup sheet")
        shutil.copy(STICK, home.state_dir / "whole.img")

    with subtest("damage is found before the day it's needed"):
        home.succeed("mount /dev/sda1 /mnt")
        home.succeed("for f in $(find /mnt/otium-backup/data -type f); do dd if=/dev/zero of=$f bs=1k seek=1 count=1 conv=notrunc status=none; done")
        home.succeed("umount /mnt", "rm /var/lib/otium-backup/read-back", "otium-backup now || true", timeout=600)
        home.succeed("mkdir -p /var/lib/signup", "echo es > /var/lib/signup/language")  # as after a Spanish phone's sign-up
        assert "está dañada" in notices()[-1] and len(notices()) == 7, notices()

    with subtest("a new server gets the home back from the drive, then its photos, and only then uses the drive for backups"):
        whole = home.state_dir / "whole.img"
        home.crash()
        new.start()
        new.wait_for_unit("multi-user.target", timeout=600)
        plug_in(new, whole)
        new.succeed(f"cat > /tmp/sheet <<'E'\n{sheet}E", "otium-backup restore < /tmp/sheet")
        new.wait_until_succeeds("test -e /var/lib/otium/home.json", timeout=900)
        new.succeed("systemctl start restic-backups-home.service", "test ! -e /var/lib/otium-backup/last-good")
        new.wait_until_succeeds("test -e /run/otium-immich-made", timeout=900)
        new.succeed("grep beach /var/lib/immich/data/upload/beach")
        assert "Photos: all backed up 20" in new.succeed("otium-backup now", timeout=600)
  '';
}
