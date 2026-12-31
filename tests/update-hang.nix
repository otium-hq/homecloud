# A release that hangs before the updater's own check is undone too. That time limit is only for a release on trial: not for a
# home that waits for its owner to sign up, and not while the data is put back. And a damaged download changes nothing.
{ pkgs, lib, ... }:
let
  homes = import ./update-homes.nix { inherit pkgs lib; };
  short = { otium.update = { patience = 60; startup = 60; }; };
in
{
  name = "update-hang";

  nodes = {
    unsigned.imports = [ (homes.unsigned 1) short ];
    home.imports = [ (homes.home 1) short ];
    # Only built, never started by themselves
    hanging = {
      imports = [ (homes.home 2) short ];
      systemd.services.home-values.serviceConfig.ExecStartPre = "${pkgs.coreutils}/bin/sleep infinity"; # every app waits for this one
    };
    broken = {
      imports = [ (homes.home 3) ];
      otium.update.patience = 60;
      systemd.services.docker-ntfy.enable = lib.mkForce false;
    };
    platform = { nodes, ... }: homes.platform [ nodes.hanging nodes.broken ];
  };

  testScript = { nodes, ... }: ''
    ON_TRIAL = "ls /sys/firmware/efi/efivars/LoaderBootCountPath-*"  # systemd-boot counts this start, so the limit is on
    BOOT = "cat /proc/sys/kernel/random/boot_id"

    with subtest("a home that waits for its owner to sign up doesn't restart by itself"):
        unsigned.start(allow_reboot=True)
        unsigned.wait_for_unit("multi-user.target")
        unsigned.succeed(ON_TRIAL)
        unsigned.fail("systemctl is-active home-values.service")
        boot = unsigned.succeed(BOOT)
        unsigned.sleep(150)
        assert unsigned.succeed(BOOT) == boot
        unsigned.shutdown()

  '' + homes.script + ''
    def update(number: int, system: str) -> None:
        publish(number, system)
        home.succeed("systemctl start update-download.service", "systemctl start --no-block update-install.service")
        front_door_closes(180)
        home.connected = False
        home.wait_until_succeeds(f"grep -x {number} /etc/otium-release", timeout=600)

    def is_back(number: int) -> None:
        home.wait_until_succeeds(f"grep -x {number} /var/lib/otium-update/failed", timeout=600)
        home.wait_for_unit("owner-accounts.service", timeout=900)
        home.wait_for_unit("caddy.service")
        assert release() == "1", release()
        assert "keep-me" in api("tags/")
        home.wait_until_succeeds("test ! -e /var/lib/otium-update/tell", timeout=300)

    with subtest("a damaged download is refused, and the home goes on as it was"):
        agents_answer()
        publish(2, "${nodes.hanging.system.build.toplevel}")
        platform.succeed("touch /srv/damaged")
        home.fail("systemctl start update-download.service")
        home.fail("systemctl start update-install.service")
        home.succeed("grep 'could.*t be downloaded' /var/lib/otium-update/blocked")
        home.wait_for_unit("caddy.service")
        assert release() == "1", release()
        platform.succeed("rm /srv/damaged")

    with subtest("a release that hangs while it starts gets its two tries, then it's undone"):
        token = sign_in()
        update(2, "${nodes.hanging.system.build.toplevel}")
        for _ in range(2):  # each time it restarts by itself
            home.wait_until_succeeds("grep -x 2 /etc/otium-release", timeout=600)
            home.wait_until_succeeds("systemctl show -P ActiveState home-values.service | grep -x activating", timeout=60)
            home.fail("systemctl is-active caddy.service")
            home.connected = False
        is_back(2)
        assert notices(token) == ["An update didn't work. Everything is as it was."], notices(token)
        assert [path for path, _ in reports()] == ["/result/2/start"], reports()

    with subtest("putting the data back may take longer than a new release gets to start"):
        # The view is only made again, and waits, when the copy is loaded
        home.succeed(
            "runuser -u postgres -- psql -v ON_ERROR_STOP=1 paperless -c 'create table pause as select 0 as seconds' "
            "-c 'create materialized view slow as select pg_sleep(seconds) is null as done from pause' -c 'update pause set seconds = 180'"
        )
        agents_answer()
        update(3, "${nodes.broken.system.build.toplevel}")
        home.connected = False
        home.wait_until_succeeds("grep -x 1 /etc/otium-release", timeout=600)
        home.succeed(ON_TRIAL)
        boot = home.succeed(BOOT)
        is_back(3)
        assert home.succeed(BOOT) == boot
        home.wait_until_fails("ls /boot/loader/entries | grep -F +", timeout=300)  # and it's marked as good
  '';
}
