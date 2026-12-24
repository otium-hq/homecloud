# One broken app can't keep a home from its updates. The release that repairs it gets in, with its data; a release that
# breaks another app is still undone; and one that leaves everything as good as it was stays, and the owner hears what's
# still broken. A release whose front door doesn't open is undone too.
# A lost phone that isn't signed out of everything yet doesn't keep a home from them either, and no update or its undoing
# lets that phone back in.
{ pkgs, lib, ... }:
let
  cfg = import ../cfg.nix;
  homes = import ./update-homes.nix { inherit pkgs lib; };
  # Each app here breaks when its file is there, until the file is gone or a release comes without this
  breaks = app: { systemd.services."docker-${app}".serviceConfig.ExecStartPre = lib.mkBefore [ "${pkgs.coreutils}/bin/test ! -e /var/${app}-broken" ]; };
  home = release: {
    imports = [ (homes.home release) (breaks "paperless") ];
    otium.update.patience = 300;
    environment.etc."refuse.sql".text = refuse;
    otium.openclaw.model = { baseUrl = "http://127.0.0.1:1/v1"; name = "never-asked"; }; # without one it takes no reminders
  };
  closed = release: { imports = [ (home release) ]; systemd.services.caddy.serviceConfig.ExecStartPre = "${pkgs.coreutils}/bin/false"; };
  # With this, chat works but takes no new password
  refuse = "
    create function no() returns trigger language plpgsql as 'begin raise exception ''no''; end';
    create trigger no before update of password_hash on users for each row execute function no();
  ";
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
    closed = closed 5;
    closedAgain = closed 6;
    platform = { nodes, ... }: homes.platform [ nodes.breaking nodes.repaired nodes.changed nodes.closed nodes.closedAgain ];
  };

  testScript = { nodes, ... }: homes.script + ''
    TOKEN = json.load(open("${pkgs.callPackage ./home.nix { }}"))["enrol_token"]
    OPENCLAW = "docker exec openclaw node dist/index.js"

    def update(number: int, system: str) -> None:
        """Start the update, up to where the home is about to restart."""
        publish(number, system)
        home.succeed("systemctl start update-download.service", "systemctl start --no-block update-install.service")
        front_door_closes(500)  # it waits 300 seconds for the broken app first
        home.connected = False

    def stays(number: int) -> None:
        home.wait_until_succeeds(f"grep -x {number} /etc/otium-release && test ! -e /var/lib/otium-update/trying", timeout=600)
        home.wait_for_unit("caddy.service")
        home.wait_until_succeeds("systemctl show -P ActiveState update-done.service | grep -x inactive", timeout=500)

    def goes_back(number: int, to: int, seconds: int, meanwhile: str = "true") -> None:
        # Reason: a restart in the middle of a command breaks the test's shell, so keep still until shortly before it
        if release() == str(number):
            home.succeed(meanwhile, f"sleep {seconds}")
            home.connected = False
        home.wait_until_succeeds(f"grep -x {number} /var/lib/otium-update/failed", timeout=600)
        home.wait_for_unit("owner-accounts.service", timeout=900)
        home.wait_until_succeeds("test ! -e /var/lib/otium-update/tell", timeout=300)  # the owner was told
        assert release() == str(to), release()
        assert "keep-me" in api("tags/")
        home.wait_for_unit("caddy.service")

    def phone_signs_up(token: str, key: str) -> dict[str, str]:
        """What the phone holds from then on."""
        body = json.dumps({"token": token, "phone_key": key * 32})
        got = json.loads(home.wait_until_succeeds(f"curl -sS --fail --json '{body}' http://127.0.0.1:${toString cfg.signup.port}/enrol", timeout=60))
        return got | {"matrix_token": sign_in()}

    def gets_into(phone: dict[str, str]) -> set[str]:
        tries = {
            "notifications": f"-u phone:{phone['ntfy_password']} http://127.0.0.1:${toString cfg.ntfy.port}/upcheck/auth",
            "chat": f"-H 'Authorization: Bearer {phone['matrix_token']}' {MATRIX}/account/whoami",
            "documents": f"-H 'Authorization: Token {phone['paperless_token']}' {PAPERLESS}/tags/",
            "calendar": f"-u ada:{phone['radicale_password']} -X PROPFIND http://127.0.0.1:${toString cfg.radicale.port}/ada/",
        }
        return {app for app, what in tries.items() if home.execute(f"curl -sS --fail --max-time 20 -o /dev/null {what}")[0] == 0}

    EVERYTHING = {"notifications", "chat", "documents", "calendar"}

    agents_answer()
    phone = phone_signs_up(TOKEN, "1")
    assert gets_into(phone) == EVERYTHING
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
        agents_answer()
        assert "likes tea" in home.succeed("docker exec openclaw sh -c 'cat ~/.openclaw/workspace/note.md'")
        assert "bins" in home.succeed(f"{OPENCLAW} cron list --json --token {gateway}")
        assert "keep-me" in api("tags/")
        phone = phone_signs_up(home.succeed("otium-phone new-code").splitlines()[0], "2")
        assert gets_into(phone) == EVERYTHING
        told = notices(phone["matrix_token"])
        assert len(told) == 1, told  # the one about release 2

    with subtest("a lost phone that two apps still let in blocks nothing: one is broken, one works but refuses to sign it out"):
        home.succeed(
            "runuser -u postgres -- psql -v ON_ERROR_STOP=1 synapse < /etc/refuse.sql", "touch /var/paperless-broken", "docker kill paperless",
        )
        home.execute("timeout 5 otium-phone sign-out")
        home.wait_until_succeeds("grep 'chat, documents' /var/lib/signup/sign-out", timeout=300)
        update(4, "${nodes.changed.system.build.toplevel}")
        home.wait_until_succeeds("grep -x 4 /etc/otium-release && systemctl show -P ActiveState update-check.service | grep -x activating", timeout=300)
        home.succeed("test -e /var/lib/signup/sign-out")
        home.crash()  # after the copy, and before the first attempt in the new release: it's still on the list
        home.start(allow_reboot=True)
        stays(4)
        assert "NTFY_KEEPALIVE_INTERVAL=50s" in home.succeed("docker exec ntfy env")
        assert gets_into(phone) == {"chat"}
        told = notices(phone["matrix_token"])
        assert len(told) == 3 and "into: chat, documents." in told[1] and told[2].endswith("either: documents."), told

    with subtest("a release whose front door doesn't open is undone, and the phone gets back into nothing"):
        home.succeed("rm /var/paperless-broken", "systemctl restart docker-paperless.service")
        home.wait_until_succeeds("test -e /var/lib/otium/sign-out/documents", timeout=900)
        assert gets_into(phone) == {"chat"}
        update(5, "${nodes.closed.system.build.toplevel}")
        goes_back(5, to=4, seconds=0)
        assert gets_into(phone) == {"chat"}
        home.succeed("runuser -u postgres -- psql synapse -c 'drop trigger no on users'")
        home.wait_until_fails("test -e /var/lib/signup/sign-out", timeout=900)
        assert gets_into(phone) == set()

    with subtest("a phone that was signed out completely in a release that's then undone is out again before the front door opens"):
        phone = phone_signs_up(home.succeed("otium-phone new-code").splitlines()[0], "3")
        assert gets_into(phone) == EVERYTHING
        update(6, "${nodes.closedAgain.system.build.toplevel}")
        goes_back(6, to=4, seconds=0, meanwhile="timeout 5 otium-phone sign-out || test -e /var/lib/signup/sign-out")
        home.succeed("journalctl -b -1 -u sign-out.service | grep 'Finished Sign the old phone out'")  # there it was done
        assert gets_into(phone) == set()
        signed_out, opened = (int(home.succeed(f"systemctl show -P {when}").strip()) for when in [
            "InactiveEnterTimestampMonotonic sign-out.service", "ActiveEnterTimestampMonotonic caddy.service",
        ])
        assert 0 < signed_out < opened, (signed_out, opened)
        assert [path for path, _ in reports()] == [
            "/result/2/notifications", "/result/3/ok", "/result/4/ok", "/result/4/still-documents", "/result/5/front-door",
            "/result/6/front-door",
        ], reports()
  '';
}
