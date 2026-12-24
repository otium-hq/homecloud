# One broken app can't keep a home from its updates. The release that repairs it gets in, with its data; a release that
# breaks another app is still undone; and one that leaves everything as good as it was stays, and the owner hears what's
# still broken. A release whose front door doesn't open is undone too.
{ pkgs, lib, ... }:
let
  cfg = import ../cfg.nix;
  homes = import ./update-homes.nix { inherit pkgs lib; };
  # Each app here breaks when its file is there, until the file is gone or a release comes without this
  breaks = app: { systemd.services."docker-${app}".serviceConfig.ExecStartPre = lib.mkBefore [ "${pkgs.coreutils}/bin/test ! -e /var/${app}-broken" ]; };
  home = release: { imports = [ (homes.home release) (breaks "radicale") ]; otium.update.patience = 240; };
in
{
  name = "update-broken";

  nodes = {
    home.imports = [ (home 1) (breaks "openclaw") ];
    # Only built, never started
    breaking = {
      imports = [ (home 2) ];
      systemd.services.docker-ntfy.enable = lib.mkForce false;
      systemd.services.docker-openclaw.serviceConfig.ExecStartPre = lib.mkBefore [ "${pkgs.coreutils}/bin/rm -rf /var/lib/openclaw/state" ];
    };
    repaired = home 3;
    changed = {
      imports = [ (home 4) ];
      virtualisation.oci-containers.containers.ntfy.environment.NTFY_KEEPALIVE_INTERVAL = "50s";
    };
    closed = {
      imports = [ (home 5) ];
      systemd.services.caddy.serviceConfig.ExecStartPre = "${pkgs.coreutils}/bin/false";
    };
    platform = { nodes, ... }: homes.platform [ nodes.breaking nodes.repaired nodes.changed nodes.closed ];
  };

  testScript = { nodes, ... }: homes.script + ''
    OPENCLAW = "docker exec openclaw node dist/index.js"

    def update(number: int, system: str) -> None:
        """Start the update, up to where the home is about to restart."""
        publish(number, system)
        home.succeed("systemctl start update-download.service", "systemctl start --no-block update-install.service")
        front_door_closes(400)  # it waits 240 seconds for the broken app first
        home.connected = False

    def stays(number: int) -> None:
        home.wait_until_succeeds(f"grep -x {number} /etc/otium-release && test ! -e /var/lib/otium-update/trying", timeout=600)
        home.wait_for_unit("caddy.service")
        home.wait_until_succeeds("systemctl show -P ActiveState update-done.service | grep -x inactive", timeout=400)
        assert "keep-me" in api("tags/")

    def goes_back(number: int, to: int, seconds: int) -> None:
        # Reason: a restart in the middle of a command breaks the test's shell, so keep still until shortly before it
        if release() == str(number):
            home.succeed(f"sleep {seconds}")
            home.connected = False
        home.wait_until_succeeds(f"grep -x {number} /var/lib/otium-update/failed", timeout=600)
        home.wait_for_unit("owner-accounts.service", timeout=900)
        home.wait_until_succeeds("test ! -e /var/lib/otium-update/tell", timeout=300)  # the owner was told
        assert release() == str(to), release()
        assert "keep-me" in api("tags/")
        home.wait_for_unit("caddy.service")

    agents_answer()
    token = sign_in()
    gateway = home.succeed("cat /var/lib/openclaw/token").strip()

    with subtest("while the agents are broken, a release that breaks the notifications is undone, and the agents' data is put back"):
        home.succeed(
            "docker exec openclaw sh -c 'mkdir -p ~/.openclaw/workspace && echo likes tea > ~/.openclaw/workspace/note.md'",
            f"{OPENCLAW} cron add --name bins --message hi --no-deliver --exact --json --cron '0 8 * * *' --token {gateway}",
            "touch /var/openclaw-broken", "docker kill openclaw",
        )
        update(2, "${nodes.breaking.system.build.toplevel}")
        goes_back(2, to=1, seconds=150)
        home.fail("curl -sS --fail http://127.0.0.1:${toString cfg.openclaw.port}/readyz")

    with subtest("the release that repairs them stays, and they know what they knew"):
        update(3, "${nodes.repaired.system.build.toplevel}")
        stays(3)
        agents_answer()
        assert "likes tea" in home.succeed("docker exec openclaw sh -c 'cat ~/.openclaw/workspace/note.md'")
        assert "bins" in home.succeed(f"{OPENCLAW} cron list --json --token {gateway}")
        assert len(notices(token)) == 1, notices(token)  # the one about release 2

    with subtest("while the calendar is broken, a release that changes another app stays, and the owner hears what's still broken"):
        home.succeed("touch /var/radicale-broken", "docker kill radicale")
        update(4, "${nodes.changed.system.build.toplevel}")
        stays(4)
        assert "NTFY_KEEPALIVE_INTERVAL=50s" in home.succeed("docker exec ntfy env")
        told = notices(token)
        assert len(told) == 2 and told[1].endswith("either: calendar."), told

    with subtest("a release whose front door doesn't open is undone"):
        home.succeed("rm /var/radicale-broken", "systemctl restart docker-radicale.service")
        update(5, "${nodes.closed.system.build.toplevel}")
        goes_back(5, to=4, seconds=0)
        assert [path for path, _ in reports()] == [
            "/result/2/notifications", "/result/3/ok", "/result/4/ok", "/result/4/still-calendar", "/result/5/front-door",
        ], reports()
  '';
}
