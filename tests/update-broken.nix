# Broken agents can't keep a home from its updates: a release that breaks another app is still undone, and the one that
# repairs them gets in, with their data. A phone that's signed out while a release is on trial stays out when it's undone.
{ pkgs, lib, ... }:
let
  cfg = import ../cfg.nix;
  phones = import ./update-phones.nix { inherit pkgs lib; };
  inherit (phones) home;
  # If wger's sync ran before a release is there to stay, Postgres couldn't start in this one any more
  beforeTheSync = {
    services.postgresql.settings.wal_level = lib.mkForce "replica";
    systemd.services.docker-wger-sync.enable = lib.mkForce false;
  };
in
{
  name = "update-broken";

  nodes = {
    home.imports = [ (home 1) (phones.breaks "openclaw") beforeTheSync ];
    # Only built, never started
    breaking = {
      imports = [ (home 2) ];
      systemd.services.docker-ntfy.enable = lib.mkForce false;
      systemd.services.docker-openclaw.serviceConfig.ExecStartPre = lib.mkBefore [ "${pkgs.coreutils}/bin/rm -rf /var/lib/openclaw/state" ];
    };
    repaired = home 3;
    platform = { nodes, ... }: phones.platform [ nodes.breaking nodes.repaired ];
  };

  testScript = { nodes, ... }: phones.script + ''
    OPENCLAW = "docker exec openclaw node dist/index.js"
    gateway = home.succeed("cat /var/lib/openclaw/token").strip()

    with subtest("while the agents are broken, a release that breaks the notifications is undone, and the agents' data is put back"):
        home.succeed(
            "docker exec openclaw sh -c 'mkdir -p ~/.openclaw/workspace && echo likes tea > ~/.openclaw/workspace/note.md'",
            f"{OPENCLAW} cron add --name bins --message hi --no-deliver --exact --json --cron '0 8 * * *' --token {gateway}",
            "touch /var/openclaw-broken", "docker kill openclaw",
        )
        update(2, "${nodes.breaking.system.build.toplevel}")
        # The owner loses the phone while the new release is on trial. Going back would bring its passwords back
        goes_back(2, to=1, seconds=180, meanwhile="timeout 5 otium-phone sign-out || test -e /var/lib/signup/sign-out")
        home.wait_until_fails("test -e /var/lib/signup/sign-out", timeout=300)
        assert gets_into(phone) == set()
        home.fail("curl -sS --fail http://127.0.0.1:${toString cfg.openclaw.port}/readyz")

    with subtest("the release that repairs them stays, and they know what they knew"):
        update(3, "${nodes.repaired.system.build.toplevel}")
        stays(3)
        home.wait_until_succeeds("curl -sS --fail http://127.0.0.1:${toString cfg.wgerSync.port}/probes/liveness", timeout=300)
        agents_answer()
        assert "likes tea" in home.succeed("docker exec openclaw sh -c 'cat ~/.openclaw/workspace/note.md'")
        assert "bins" in home.succeed(f"{OPENCLAW} cron list --json --token {gateway}")
        assert "keep-me" in api("tags/")
        phone = phone_signs_up(home.succeed("otium-phone new-code").splitlines()[0], "2")
        assert gets_into(phone) == EVERYTHING
        told = notices(phone["matrix_token"])
        # After the lost phone was signed out, and after release 2
        assert sorted(message.split(".")[0] for message in told) == ["An update didn't work", "Your home has a new password now"], told
        assert [path for path, _ in reports()] == ["/result/2/notifications", "/result/3/ok"], reports()
  '';
}
