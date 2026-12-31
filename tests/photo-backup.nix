# A first upload of the photos can take days. Meanwhile the rest of the home is backed up as always, and the owner hears
# when the originals can go. A new server opens before its photos are back; then a phone it knows sends what's missing by
# itself, and one that was signed out since the photos' last copy stays out.
{ pkgs, lib, ... }:
let
  cfg = import ../cfg.nix;
  server = { nodes, ... }: {
    imports = [ ../server/agent-door.nix ../server/sign-out.nix ];
    otium.openclaw.model = { baseUrl = "http://${nodes.storage.networking.primaryIPAddress}:9000/v1"; name = "test-model"; contextTokens = 32000; };
    virtualisation = { memorySize = 8192; cores = 4; diskSize = 30720; };
  };
  slow = "tc qdisc add dev eth1 root tbf rate 6mbit burst 64kbit latency 400ms";
in
{
  name = "photo-backup";

  nodes = {
    home = {
      imports = [ server ];
      systemd.tmpfiles.rules = [ "C /boot/otium-home.json 0600 - - - ${pkgs.callPackage ./home.nix { }}" ];
    };
    new = server;
    # A storage service that isn't ours. It also plays model-router
    storage = {
      networking.firewall.allowedTCPPorts = [ 9000 9001 ];
      environment.systemPackages = [ pkgs.jq pkgs.restic ];
      systemd.services.fake-model = {
        wantedBy = [ "multi-user.target" ];
        serviceConfig.ExecStart = "${pkgs.nodejs}/bin/node ${./fake-model.mjs}";
      };
      systemd.services.s3 = {
        wantedBy = [ "multi-user.target" ];
        serviceConfig = { StateDirectory = "s3/homes"; ExecStart = "${lib.getExe pkgs.rclone} serve s3 --addr :9001 --auth-key key-id,key-secret /var/lib/s3"; };
      };
    };
  };

  testScript = ''
    import json

    IMMICH = "http://127.0.0.1:${toString cfg.immich.port}/api"
    MATRIX = "http://127.0.0.1:${toString cfg.synapse.port}/_matrix/client/v3"
    FILM = "/var/lib/immich/data/upload/film"  # nothing Immich knows, only something big
    COMING = "test -e /var/lib/otium-backup/photos-coming"

    def password(where) -> str:
        return where.succeed("cat /var/lib/otium/password").strip()

    def immich(where, secret: str) -> str:
        """A phone's sign-in to Immich, as curl's options"""
        body = json.dumps({"email": "ada@example.org", "password": secret})
        return "-H 'Authorization: Bearer " + json.loads(where.succeed(f"curl -sS --fail --json '{body}' {IMMICH}/auth/login"))["accessToken"] + "'"

    def chat(where) -> str:
        """The same for the chat"""
        body = json.dumps({"type": "m.login.password", "identifier": {"type": "m.id.user", "user": "ada"}, "password": password(where)})
        return "-H 'Authorization: Bearer " + json.loads(where.succeed(f"curl -sS --fail --json '{body}' {MATRIX}/login"))["access_token"] + "'"

    def hears(where, text: str) -> None:
        where.succeed("systemctl start backup-watch.service")
        where.wait_until_succeeds(f"curl -sS --fail {chat(where)} {MATRIX}/sync | grep '{text}'", timeout=60)

    def kept(folder: str = "") -> list[dict]:
        """The home's copies in storage, or its photos' with /photos"""
        return json.loads(storage.succeed(f"set -a; . /tmp/sheet; HOME=/root RESTIC_REPOSITORY=$RESTIC_REPOSITORY{folder} restic --no-lock snapshots --json"))

    def bring_back() -> None:
        """The sheet on a new server, until its home is open. Its photos come after that, on a slow line"""
        new.succeed(f"cat > /tmp/sheet <<'E'\n{sheet}E", "otium-backup restore < /tmp/sheet")
        new.wait_until_succeeds("test -e /var/lib/otium/home.json", timeout=900)
        storage.succeed("${slow}")
        new.wait_for_unit("owner-accounts.service", timeout=600)

    def photos_are_in() -> None:
        storage.succeed("tc qdisc del dev eth1 root")
        new.wait_until_fails(COMING, timeout=600)
        new.wait_until_succeeds("test -e /run/otium-immich-made", timeout=600)

    storage.start()
    home.start()
    storage.wait_for_open_port(9001)
    home.wait_for_unit("owner-accounts.service", timeout=900)

    with subtest("photos that take days don't keep the rest of the home from being backed up"):
        home.succeed("printf 'key-id\nkey-secret\n' | otium-backup use s3 http://storage:9001 homes", "otium-backup now", timeout=600)
        home.wait_until_succeeds("otium-backup status | grep 'Photos: all backed up 20'", timeout=600)
        sheet = home.succeed("otium-backup sheet")
        storage.succeed(f"cat > /tmp/sheet <<'E'\n{sheet}E")
        phone = immich(home, password(home))
        home.succeed(f"head -c 200M /dev/urandom > {FILM}", "chown immich: " + FILM, "${slow}")
        home.succeed("otium-backup now", timeout=600)
        home.wait_until_succeeds("test -e /run/otium-photos-percent", timeout=120)
        before, photos_before = kept(), kept("/photos")
        home.succeed("otium-backup now", timeout=600)
        home.succeed("test -e /run/otium-photos-percent")
        assert kept()[-1]["id"] != before[-1]["id"] and kept("/photos") == photos_before

    with subtest("the owner hears to keep the originals, and when they're all there"):
        home.succeed("touch -d '2 hours ago' /var/lib/otium-backup/photos-behind")
        home.wait_until_succeeds("otium-backup status | grep -E 'Photos: [0-9]+% copied so far'", timeout=60)
        hears(home, "Keep the originals until")
        # At a new place none are yet, so not a word that they can go
        home.succeed("printf 'key-id\nkey-secret\n' | otium-backup use s3 http://storage:9001 other", "systemctl start backup-watch.service", timeout=300)
        home.fail(f"curl -sS --fail {chat(home)} {MATRIX}/sync | grep 'All the photos'")
        home.succeed("tc qdisc del dev eth1 root")
        home.wait_until_succeeds("otium-backup status | grep 'Photos: all backed up 20'", timeout=600)
        home.wait_until_fails("test -e /var/lib/otium-backup/photos-behind", timeout=60) # old copies are cleared out first
        hears(home, "All the photos in Immich are in your backup now")
        sheet = home.succeed("otium-backup sheet")
        storage.succeed(f"cat > /tmp/sheet <<'E'\n{sheet}E")

    with subtest("deleting old copies leaves both kinds, and the photos are only in their own"):
        assert kept() and kept("/photos")
        files = storage.succeed("set -a; . /tmp/sheet; HOME=/root restic --no-lock ls latest")
        assert "/var/lib/otium-copy/synapse.dump" in files and "/var/lib/immich" not in files and "immich.dump" not in files
        film = home.succeed(f"sha256sum < {FILM}")
        assert home.succeed("systemctl list-units --failed --plain --no-legend") == ""
        home.crash()

    with subtest("a new server opens before its photos are back, and Immich when they're all in"):
        new.start()
        new.wait_for_unit("multi-user.target", timeout=600)
        bring_back()
        chat(new)
        new.succeed(COMING)
        assert "Photos: still coming back" in new.succeed("otium-backup status 2>&1 || true")
        new.fail(f"curl -sS {IMMICH}/server/ping")
        photos_are_in()
        assert new.succeed(f"sha256sum < {FILM}") == film
        hears(new, "Your photos are back")

    with subtest("a phone it knows starts over with its list, so it sends again what the backup didn't have"):
        assert "SyncResetV1" in new.succeed(f"curl -sS --fail {phone} --json '{{\"types\": [\"AssetsV2\"]}}' {IMMICH}/sync/stream")

    with subtest("a phone that was signed out since the photos' last copy stays out"):
        new.succeed("otium-backup now", timeout=600)
        new.wait_until_succeeds("otium-backup status | grep 'Photos: all backed up 20'", timeout=600)
        old = password(new)
        # the phone from before, because the copy has to know it
        new.succeed(f"curl -sS --fail {phone} {IMMICH}/users/me")
        new.succeed("mkdir -p /run/systemd/system/photo-backup.service.d", "printf '[Unit]\nConditionPathExists=/nowhere\n' > /run/systemd/system/photo-backup.service.d/no.conf", "systemctl daemon-reload")
        new.succeed("otium-phone sign-out", "otium-backup now", timeout=900)
        secret = password(new)
        new.succeed("rm -rf /var/lib/otium /var/lib/otium-backup")  # a server without a home
        new.shutdown()
        new.start()
        new.wait_for_unit("multi-user.target", timeout=600)
        bring_back()
        photos_are_in()
        assert secret == password(new) != old
        assert new.succeed(f"curl -sS -o /dev/null -w '%{{http_code}}' {phone} {IMMICH}/users/me") == "401"
        immich(new, secret)

    with subtest("photos that can't come back don't keep Immich closed for good, and their backup stays untouched"):
        ask = "printf without-photos | ${lib.getExe pkgs.socat} -t 60 - UNIX-CONNECT:/run/agent-door/backup"
        before = kept("/photos")
        new.succeed("rm -rf /var/lib/otium /var/lib/otium-backup")
        new.shutdown()
        storage.succeed("mv /var/lib/s3/other/photos/keys /tmp/keys")
        new.start()
        new.wait_for_unit("multi-user.target", timeout=600)
        bring_back()
        new.wait_until_succeeds("(otium-backup status 2>&1 || true) | grep 'still coming back, but'", timeout=300)
        assert "no: only when" in new.succeed(ask)  # an agent can't stop one that has only just begun
        new.succeed("touch -d '2 days ago' /var/lib/otium-backup/photos-coming")
        hears(new, "come back from your backup")
        assert "yes: " in new.succeed(ask)
        new.wait_until_succeeds("test -e /run/otium-immich-made", timeout=600)
        immich(new, secret)
        # Reason: it remembers for five minutes which folders it has
        storage.succeed("mv /tmp/keys /var/lib/s3/other/photos/keys", "systemctl restart s3.service", "tc qdisc del dev eth1 root")
        storage.wait_for_open_port(9001)
        new.succeed("otium-backup now", timeout=600)
        new.wait_until_succeeds("otium-backup status | grep 'yours need a new place'", timeout=120)
        assert kept("/photos") == before
  '';
}
