# A home's drive dies. A new server on a newer release and the recovery sheet bring back its documents, chats and
# calendar, and its phone is still signed in.
{ pkgs, lib, ... }:
let
  cfg = import ../cfg.nix;
  # A release from before a few updates of its apps
  olderApps = pkgs.writeText "older.json" (builtins.toJSON (lib.recursiveUpdate cfg {
    paperless.image = {
      finalImageTag = "3.5.0";
      imageDigest = "sha256:8c1e2c4e0abb50576c7a09f062ed581e2d955e298a302e1e196a35338639005e";
      hash = "sha256-GnrVGFNXRvoZ1Rr/KmyJNma4pkqYveD58OLHUDhZgoM=";
    };
    synapse.image = {
      finalImageTag = "v1.160.0";
      imageDigest = "sha256:78de1d10bef02e375f861d1cc99f8bedd9381d4f9083ea8b2c22a053477b205f";
      hash = "sha256-MBn2D+5JYOEhKnJvGJ3JgUzM3oKGBNnX0PMCzQ6m2sk=";
    };
  }));
  olderRelease = pkgs.runCommand "older-release" { } ''
    mkdir $out
    cp -r ${../server} $out/server
    cp -r ${../signup} $out/signup
    cp -r ${../chat} $out/chat
    echo "builtins.fromJSON (builtins.readFile ${olderApps})" > $out/cfg.nix
  '';
  server = release: { nodes, ... }: {
    imports = [ "${release}/server/backup.nix" "${release}/server/sign-out.nix" ];
    otium.openclaw.model = { baseUrl = "http://${nodes.storage.networking.primaryIPAddress}:9000/v1"; name = "test-model"; contextTokens = 32000; };
    otium.openclaw.settings.browser.ssrfPolicy.allowedHostnames = [ nodes.storage.networking.primaryIPAddress ]; # the only website there is
    virtualisation = { memorySize = 6144; cores = 4; diskSize = 30720; };
  };
  # A picture of text, as a scanner makes, so finding it proves the text was read
  scan = pkgs.runCommand "scan.pdf" { nativeBuildInputs = [ pkgs.imagemagick ]; } ''
    magick -size 1240x600 -density 150 -font ${pkgs.dejavu_fonts}/share/fonts/truetype/DejaVuSans.ttf -pointsize 32 \
      -gravity center label:'Invoice for one zeppelin' pdf:$out
  '';
  event = pkgs.writeText "dentist.ics" (lib.concatStringsSep "\r\n" [
    "BEGIN:VCALENDAR" "VERSION:2.0" "PRODID:-//otium//test" "BEGIN:VEVENT" "UID:dentist" "DTSTAMP:20261201T090010Z"
    "DTSTART:20261224T090010Z" "SUMMARY:Dentist" "END:VEVENT" "END:VCALENDAR" ""
  ]);
  DOCUMENT = "/var/lib/paperless/media/documents/originals/0000001.pdf";
  # The first restore dies halfway: a document isn't there yet, and restic never says how many errors there were
  diesOnce = pkgs.writeShellScriptBin "restic" ''
    [[ $1 == restore && ! -e /run/died ]] || exec ${lib.getExe pkgs.restic} "$@"
    touch /run/died
    ${lib.getExe pkgs.restic} "$@" 2>&1 | grep -v "^Fatal: There were"
    rm /var/lib/otium-restore${DOCUMENT}
    exit 137
  '';
in
{
  name = "backup";

  nodes = {
    old = {
      imports = [ (server olderRelease) ];
      # Reason: this older Paperless doesn't take requests on the loopback address by itself, which our setup needs
      virtualisation.oci-containers.containers.paperless.environment.PAPERLESS_ALLOWED_HOSTS = "*";
      systemd.tmpfiles.rules = [ "C /boot/otium-home.json 0600 - - - ${pkgs.callPackage ./home.nix { }}" ];
    };
    new = { imports = [ (server ../.) ]; services.restic.backups.home.package = diesOnce; };
    # A storage service that isn't ours. It also plays model-router
    storage = {
      networking.firewall.allowedTCPPorts = [ 9000 9001 9002 ];
      environment.systemPackages = [ pkgs.restic ];
      systemd.services.fake-model = {
        wantedBy = [ "multi-user.target" ];
        serviceConfig.ExecStart = "${pkgs.nodejs}/bin/node ${./fake-model.mjs}";
      };
      systemd.services.shop = { wantedBy = [ "multi-user.target" ]; serviceConfig.ExecStart = "${pkgs.nodejs}/bin/node ${./shop.mjs}"; };
      systemd.services.s3 = {
        wantedBy = [ "multi-user.target" ];
        serviceConfig = { StateDirectory = "s3/homes"; ExecStart = "${lib.getExe pkgs.rclone} serve s3 --addr :9001 --auth-key key-id,key-secret /var/lib/s3"; };
      };
    };
  };

  testScript = { nodes, ... }: ''
    import json

    MATRIX = "http://127.0.0.1:${toString cfg.synapse.port}/_matrix/client/v3"
    PAPERLESS = "http://127.0.0.1:${toString cfg.paperless.port}/api"
    WEIGHTS = "http://127.0.0.1:${toString cfg.wger.port}/api/v2/weightentry/"
    EVENT = "http://127.0.0.1:${toString cfg.radicale.port}/ada/calendar/dentist.ics"

    BROWSER = "docker exec openclaw node dist/index.js browser"
    SHOP_HOST = "${nodes.storage.networking.primaryIPAddress}"

    def password(file: str) -> str:
        return old.succeed(f"cat /var/lib/otium/{file}").strip()

    def use(secret: str, bucket: str = "homes") -> str:
        return f"printf 'key-id\n{secret}\n' | otium-backup use s3 http://storage:9001 {bucket} 2>&1"

    ${builtins.readFile ./flip.py}

    storage.start()
    old.start()
    storage.wait_for_open_port(9001)
    old.wait_for_unit("owner-accounts.service", timeout=600)
    old.wait_until_succeeds("curl -sf http://127.0.0.1:${toString cfg.openclaw.port}/readyz", timeout=300)

    with subtest("the home has a document, a chat, an event, a weight, and an agent that knows something"):
        scan_token = password("paperless/ada.token")
        old.succeed(f"curl -sS --fail -H 'Authorization: Token {scan_token}' -F document=@${scan} {PAPERLESS}/documents/post_document/")
        old.wait_until_succeeds(f"curl -sS -H 'Authorization: Token {scan_token}' '{PAPERLESS}/documents/?query=zeppelin' | grep '\"count\":1'", timeout=180)
        login = json.dumps({"type": "m.login.password", "identifier": {"type": "m.id.user", "user": "ada"}, "password": password("matrix/ada")})
        phone = "-H 'Authorization: Bearer " + json.loads(old.succeed(f"curl -sS --fail --json '{login}' {MATRIX}/login"))["access_token"] + "'"
        room = json.loads(old.succeed(f"curl -sS --fail {phone} --json '{{}}' {MATRIX}/createRoom"))["room_id"]
        old.succeed(f"curl -sS --fail {phone} -X PUT --json '{{\"msgtype\": \"m.text\", \"body\": \"see you at noon\"}}' '{MATRIX}/rooms/{room}/send/m.room.message/1'")
        calendar = f"-u ada:{password('radicale/ada')}"
        old.succeed(
            "docker exec openclaw node dist/index.js agent --agent main --session-id s1 --message 'my dog is called Quark' --json",
            "docker exec openclaw sh -c 'mkdir -p ~/.openclaw/workspace && echo likes tea > ~/.openclaw/workspace/note.md'",
        )
        old.succeed(f"{BROWSER} open 'http://{SHOP_HOST}:9002/?name=ada'")
        old.wait_until_succeeds(f"grep -aq '{SHOP_HOST}' /var/lib/openclaw/state/browser/openclaw/user-data/Default/Cookies", timeout=60)
        old.succeed(f"curl -sS --fail {calendar} -T ${event} -H 'Content-Type: text/calendar' {EVENT}")
        weighs = f"-H 'Authorization: Token {password('wger/ada.token')}'"
        old.succeed(f"curl -sS --fail {weighs} --json '{{\"date\": \"2026-12-24T09:00:00Z\", \"weight\": \"81.4\"}}' {WEIGHTS}")

    with subtest("a wrong key gets a plain no at once, and changes nothing"):
        code, answer = old.execute(use("guess"), timeout=30)
        assert code == 1 and "no: the storage service refused the key" in answer, answer
        old.fail("test -e /var/lib/otium-backup/sheet")

    with subtest("it backs up while everything runs"):
        code, answer = old.execute("otium-backup status 2>&1")
        assert code == 1 and "everything is gone" in answer, answer
        # Somewhere else first, with a double click, and then here while that one's first backup still runs
        clicks = old.succeed(f"{use('key-secret', 'first')} & {use('key-secret', 'first')} & wait")
        assert sorted(line[:3] for line in clicks.splitlines()) == ["no:", "yes"] and "right now" in clicks, clicks
        code, answer = old.execute(use("key-secret"))
        assert code == 0 and answer.startswith("yes:"), answer
        print(old.succeed("otium-backup now", timeout=600))
        assert storage.succeed("ls /var/lib/s3/homes/snapshots") != "", "it says yes, and there's nothing"
        old.succeed("otium-backup status")
        assert old.succeed("systemctl list-units --failed --plain --no-legend") == ""
        sheet = old.succeed("otium-backup sheet")

    with subtest("a copy that dies halfway doesn't count as a good one, and the next lets a starting OpenClaw start"):
        old.execute("timeout -s KILL 0.3 otium-copy")
        assert "stopped halfway" in old.succeed("cat /var/lib/otium-copy/failed")
        assert old.succeed("systemctl restart docker-openclaw.service", "otium-copy", "systemctl show -P NRestarts docker-openclaw.service", timeout=600).split()[-1] == "0"

    old.succeed("truncate -s 0 /root/.cache/restic/*/version", "sync")  # what a badly timed power cut leaves
    old.crash()  # and its drive is gone
    new.start()

    with subtest("a new server and the sheet bring it all back, but for one file that's damaged there"):
        storage.succeed(f"cat > /tmp/sheet <<'E'\n{sheet}E")
        flip("/var/lib/paperless/media/documents/thumbnails/0000001.webp")
        new.wait_for_unit("multi-user.target", timeout=300)
        answer = new.fail(f"echo '{sheet}' | sed s/RESTIC_PASSWORD=./RESTIC_PASSWORD=x/ | otium-backup restore 2>&1")
        assert "no: the password doesn't open that backup" in answer, answer
        new.succeed(f"cat > /tmp/sheet <<'E'\n{sheet}E")
        print(new.succeed("otium-backup restore < /tmp/sheet"))
        new.wait_until_succeeds("test -e /var/lib/otium/home.json", timeout=900)
        new.wait_for_unit("owner-accounts.service", timeout=600)
        new.wait_until_succeeds("curl -sf http://127.0.0.1:${toString cfg.openclaw.port}/readyz", timeout=300)
        found = new.succeed(f"curl -sS -H 'Authorization: Token {scan_token}' '{PAPERLESS}/documents/?query=zeppelin'")
        assert '"count":1' in found, found
        assert "see you at noon" in new.succeed(f"curl -sS --fail {phone} '{MATRIX}/rooms/{room}/messages?dir=b'")
        new.succeed("grep -aq 'my dog is called Quark' /var/lib/openclaw/state/agents/main/agent/openclaw-agent.sqlite*")
        assert "likes tea" in new.succeed("docker exec openclaw sh -c 'cat ~/.openclaw/workspace/note.md'")
        new.succeed(f"{BROWSER} open http://{SHOP_HOST}:9002/")
        assert "Welcome back, ada" in new.succeed(f"{BROWSER} snapshot")
        assert "81.40" in new.succeed(f"curl -sS --fail {weighs} {WEIGHTS}")
        assert "Dentist" in new.succeed(f"curl -sS --fail {calendar} {EVENT}")
        new.fail("test -e /var/lib/paperless/media/documents/thumbnails/0000001.webp")
        new.succeed("test -e /run/died && test -s ${DOCUMENT}")  # the restore that died didn't count
        new.succeed("systemctl start backup-watch.service")
        new.wait_until_succeeds(f"curl -sS --fail {phone} {MATRIX}/sync | grep 'are missing: paperless/media/documents/thumbnails/0000001.webp'", timeout=60)

    with subtest("a server that has a home refuses another"):
        assert "already has a home" in new.fail("otium-backup restore < /tmp/sheet 2>&1")

    with subtest("and it goes on backing up to the same place"):
        before = storage.succeed("ls /var/lib/s3/homes/snapshots")
        answer = new.fail("otium-backup now 2>&1", timeout=600)
        assert "part of the backup is damaged. Last backed up: 20" in answer, answer
        assert storage.succeed("ls /var/lib/s3/homes/snapshots") != before
        new.succeed("rm /var/lib/otium-backup/problem")  # as after the next one, which reads another part back
        assert "is damaged" in new.fail("otium-backup status 2>&1")
        assert new.succeed("systemctl list-units --failed --plain --no-legend") == ""
        new.shutdown()

    with subtest("the old server, switched on again, leaves the backup to the new one"):
        before = storage.succeed("ls /var/lib/s3/homes/snapshots")
        old.start()
        old.wait_for_unit("multi-user.target", timeout=300)
        answer = old.fail("otium-backup now 2>&1", timeout=600)
        assert "lives on another server" in answer, answer
        assert storage.succeed("ls /var/lib/s3/homes/snapshots") == before

    with subtest("a server on an older release refuses it, instead of breaking the data"):
        old.succeed("rm /var/lib/otium/home.json", f"cat > /tmp/sheet <<'E'\n{sheet}E")
        answer = old.fail("otium-backup restore < /tmp/sheet 2>&1")
        assert "newer release" in answer, answer
  '';
}
