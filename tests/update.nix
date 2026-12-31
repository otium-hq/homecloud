# A home takes a new release by itself: signed by us, downloaded from a server that only hands out files, started at night,
# and closed to the outside until every app works. The owner's data is still there, also after a release that damages it or
# one that can't even start: then the home goes back by itself, says so once, and doesn't try that release again. Its
# agents are in the chat each time, also while the front door is still shut. Once a release stays the chats are encrypted,
# and Mercury answers there.
agents:
{ pkgs, lib, ... }:
let
  homes = import ./update-homes.nix { inherit pkgs lib; };
  home = release: {
    imports = [ (homes.home release) ../server/agents.nix ./model.nix ];
    otium.workspaces = agents;
    virtualisation.memorySize = lib.mkForce 8192;
  };
in
{
  name = "update";

  nodes = {
    # As the releases before the chats were encrypted
    home = { imports = [ (home 1) ]; systemd.services.encrypted-chats.enable = false; };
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
    platform = { nodes, ... }: homes.platform [ nodes.second nodes.damaging nodes.dead ];
  };

  testScript = { nodes, ... }: homes.script + ''
    def install() -> None:
        # Reason: an app that isn't up yet makes the night longer than this test wants to wait
        agents_answer()
        home.succeed("systemctl start --no-block update-install.service")

    def mercury_answers(words: str) -> None:
        """Encrypted, and while no phone of the owner's is there. Their next one reads it."""
        home.succeed("systemctl start encrypted-chats.service")  # or waits for the one that runs
        chat("say ada $(cat /var/lib/otium/matrix/mercury.room) --keys $(mktemp -u)", words)
        retry(lambda _last_try: f"heard: {words}" in read("mercury"), timeout_seconds=180)
        assert f"heard: {words}" in read("mercury", "$(mktemp -u)")
        plain = f"SELECT count(*) FROM event_json WHERE json LIKE '%{words}%'"
        assert home.succeed(f'runuser -u postgres -- psql -Atc "{plain}" synapse').strip() == "0"

    def power_cut() -> None:
        home.crash()
        home.start(allow_reboot=True)

    home.succeed("echo scan > /var/lib/paperless/media/scan.pdf", "sync")  # an older scan, not one from seconds before the cut

    with subtest("it finds the new release and gets it, and nothing changes yet"):
        publish(2, "${nodes.second.system.build.toplevel}")
        home.fail("nix-store --check-validity ${nodes.second.system.build.toplevel}")
        home.succeed("systemctl start update-download.service")
        home.succeed("nix-store --check-validity ${nodes.second.system.build.toplevel}")
        assert release() == "1", release()
        publish(7, "${nodes.second.system.build.toplevel}")
        home.fail("systemctl start update-download.service", "test -e /var/lib/otium-update/next")  # it says it's 2
        publish(2, "${nodes.second.system.build.toplevel}")
        home.succeed("systemctl start update-download.service")
        home.succeed("systemctl show -P NextElapseUSecRealtime update-install.timer | grep -E ' 0[34]:.* C[SD]T'")  # night in Chicago

    with subtest("while the drive is too full nothing changes, and after seven nights the owner hears why, once"):
        agents_answer()  # or every night waits for them
        home.succeed("fallocate -l $(($(df --output=avail -B 1G / | tail -n 1) - 10))G /var/full")
        for night in range(1, 9):
            home.fail("systemctl reset-failed update-install.service; systemctl start update-install.service")
            told = read("otium")
            assert len(told) == (night >= 7), (night, told)
        assert "7 nights" in told[0] and "20 GB" in told[0], told
        home.succeed("touch /var/lib/otium-update/asked")  # as when the owner asks for one
        home.fail("systemctl reset-failed update-install.service; systemctl start update-install.service")
        told = read("otium")
        assert len(told) == 2 and "wasn't updated" in told[1] and "20 GB" in told[1], told
        home.wait_for_unit("caddy.service")
        home.succeed("rm /var/full", "sync")  # or the power cut brings it back

    with subtest("when the boot menu can't be written, the home stays open and as it was"):
        home.succeed("mount -o remount,ro /boot")
        home.fail("systemctl reset-failed update-install.service; systemctl start update-install.service")
        assert "couldn't be prepared" in home.succeed("tail -n 1 /var/lib/otium-update/blocked")
        home.wait_for_unit("caddy.service")
        home.succeed("test ! -e /var/lib/otium-update/trying", "test -s /var/lib/otium-copy/wger.dump", "mount -o remount,rw /boot")
        old = home.succeed("echo old > /tmp/old && nix-store --add /tmp/old").strip()  # stands in for a release from long ago
        home.succeed("sync")

    with subtest("at night it starts in the new release, with the owner's data"):
        install()
        front_door_closes(120)  # then the copy starts
        power_cut()  # while the data is being copied: still the old release, and open to the outside
        home.wait_for_unit("caddy.service", timeout=900)
        home.wait_for_unit("owner-accounts.service", timeout=900)
        assert release() == "1", release()
        agents_answer()
        answer = home.succeed("printf 'update\nhome\nstart' | ${lib.getExe pkgs.socat} -t 60 - UNIX-CONNECT:/run/agent-door/ask")  # the owner asks for it
        assert "starts in 2 minutes" in answer, answer
        home.connected = False
        home.wait_until_succeeds("grep -x 2 /etc/otium-release", timeout=720)
        home.wait_until_succeeds("systemctl show -P ActiveState update-check.service | grep activating", timeout=300)
        power_cut()  # in the new release, before it's known to work: it goes on there
        home.wait_until_succeeds("grep -x 2 /etc/otium-release && test ! -e /var/lib/otium-update/trying", timeout=1200)
        assert "keep-me" in api("tags/")
        home.succeed("grep scan /var/lib/paperless/media/scan.pdf")
        home.wait_until_succeeds("test ! -e /var/lib/otium-update/blocked", timeout=60)  # it goes a moment after trying
        home.succeed("test -s /var/lib/otium-copy/wger.dump")  # a broken app's last good copy would be in there too
        home.wait_until_fails(f"nix-store --check-validity {old}", timeout=120)
        home.succeed("nix-store --check-validity ${nodes.home.system.build.toplevel}")  # the one before stays
        home.wait_for_unit("caddy.service")
        platform.wait_until_succeeds("grep /result/2/ok /var/log/caddy/reports", timeout=60)
        # There's no way back from that, so not while it's on trial, but right after
        home.succeed("journalctl -b -o cat -u encrypted-chats.service | grep 'unmet condition'")
        home.wait_until_succeeds("journalctl -b -o cat -u encrypted-chats.service | grep ^Finished", timeout=60)
        agents_answer()
        mercury_answers("after the update")
        home.wait_until_succeeds("test ! -e /var/lib/otium-update/asked", timeout=300)  # they got their answer
        assert "is up to date" in read("otium")[-1]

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
        mercury_answers(f"after release {number}")
        home.succeed("systemctl start update-download.service")
        home.fail("test -e /var/lib/otium-update/next")

    with subtest("a release that damages the documents is undone, documents and all"):
        goes_back(3, "${nodes.damaging.system.build.toplevel}", "notifications")

    with subtest("so is one that can't start"):
        goes_back(4, "${nodes.dead.system.build.toplevel}", "start")
        # What we get to know: the release and what failed, and no word about which home
        assert reports() == [("/result/2/ok", "none"), ("/result/3/notifications", "none"), ("/result/4/start", "none")], reports()
  '';
}
