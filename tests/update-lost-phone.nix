# A lost phone that isn't signed out of everything yet doesn't keep a home from its updates, and no update or its undoing
# lets that phone back in. A release that leaves everything as good as it was stays, and the owner hears what's still
# broken. One whose front door doesn't open is undone.
{ pkgs, lib, ... }:
let
  phones = import ./update-phones.nix { inherit pkgs lib; };
  home = release: { imports = [ (phones.home release) (phones.breaks "paperless") ]; environment.etc."refuse.sql".text = refuse; };
  closed = release: { imports = [ (home release) ]; systemd.services.caddy.serviceConfig.ExecStartPre = "${pkgs.coreutils}/bin/false"; };
  # With this, chat works but signs no phone out. The home's own devices still go
  refuse = "
    create function no() returns trigger language plpgsql as 'begin raise exception ''no''; end';
    create trigger no before delete on devices for each row when (coalesce(old.display_name, '') not like 'OTIUM home%') execute function no();
  ";
in
{
  name = "update-lost-phone";

  nodes = {
    home = home 1;
    # Only built, never started
    changed = {
      imports = [ (home 2) ];
      virtualisation.oci-containers.containers.ntfy.environment.NTFY_KEEPALIVE_INTERVAL = "50s";
    };
    closed = closed 3;
    closedAgain = closed 4;
    platform = { nodes, ... }: phones.platform [ nodes.changed nodes.closed nodes.closedAgain ];
  };

  testScript = { nodes, ... }: phones.script + ''
    with subtest("a lost phone that two apps still let in blocks nothing: one is broken, one works but refuses to sign it out"):
        home.succeed(
            "runuser -u postgres -- psql -v ON_ERROR_STOP=1 synapse < /etc/refuse.sql", "touch /var/paperless-broken", "docker kill paperless",
        )
        home.execute("timeout 5 otium-phone sign-out")
        home.wait_until_succeeds("grep 'chat, documents' /var/lib/signup/sign-out", timeout=300)
        update(2, "${nodes.changed.system.build.toplevel}")
        home.wait_until_succeeds("grep -x 2 /etc/otium-release && systemctl show -P ActiveState update-check.service | grep -x activating", timeout=300)
        home.succeed("test -e /var/lib/signup/sign-out")
        home.crash()  # after the copy, and before the first attempt in the new release: it's still on the list
        home.start(allow_reboot=True)
        stays(2)
        assert "NTFY_KEEPALIVE_INTERVAL=50s" in home.succeed("docker exec ntfy env")
        assert gets_into(phone) == {"chat"}
        told = notices(phone["matrix_token"])
        assert len(told) == 2 and "into: chat, documents." in told[0] and told[1].endswith("either: documents."), told

    with subtest("a release whose front door doesn't open is undone, and the phone gets back into nothing"):
        home.succeed("rm /var/paperless-broken", "systemctl restart docker-paperless.service")
        home.wait_until_succeeds("test -e /var/lib/otium/sign-out/documents", timeout=900)
        assert gets_into(phone) == {"chat"}
        update(3, "${nodes.closed.system.build.toplevel}")
        goes_back(3, to=2, seconds=0)
        assert gets_into(phone) == {"chat"}
        home.succeed("runuser -u postgres -- psql synapse -c 'drop trigger no on devices'")
        home.wait_until_fails("test -e /var/lib/signup/sign-out", timeout=900)
        assert gets_into(phone) == set()

    with subtest("a phone that was signed out completely in a release that's then undone is out again before the front door opens"):
        phone = phone_signs_up(home.succeed("otium-phone new-code").splitlines()[0], "2")
        assert gets_into(phone) == EVERYTHING
        update(4, "${nodes.closedAgain.system.build.toplevel}")
        goes_back(4, to=2, seconds=0, meanwhile="timeout 5 otium-phone sign-out || test -e /var/lib/signup/sign-out")
        home.succeed("journalctl -b -1 -u sign-out.service | grep 'Finished Sign the old phone out'")  # there it was done
        assert gets_into(phone) == set()
        signed_out, opened = (int(home.succeed(f"systemctl show -P {when}").strip()) for when in [
            "InactiveEnterTimestampMonotonic sign-out.service", "ActiveEnterTimestampMonotonic caddy.service",
        ])
        assert 0 < signed_out < opened, (signed_out, opened)
        assert [path for path, _ in reports()] == [
            "/result/2/ok", "/result/2/still-documents", "/result/3/front-door", "/result/4/front-door",
        ], reports()
  '';
}
