# The owner keeps photos and videos in Immich, signed in with the home's one password, and a lost phone is signed out of
# it too. Nobody outside can make themselves its admin before the home has made the owner's account, also when Immich
# has its files but lost its database. A new server and the recovery sheet bring them all back as they were: thumbnails,
# and the copy of a video a browser can play.
{ pkgs, lib, ... }:
let
  cfg = import ../cfg.nix;
  lan = import ./lan.nix { inherit pkgs; sites = [ "immich" ]; };
  server = { nodes, ... }: {
    imports = [ ../server/backup.nix ../server/sign-out.nix ];
    otium.openclaw.model = { baseUrl = "http://${nodes.storage.networking.primaryIPAddress}:9000/v1"; name = "test-model"; contextTokens = 32000; };
    virtualisation = { memorySize = 8192; cores = 4; diskSize = 30720; };
  };
  photo = pkgs.runCommand "beach.jpg" { nativeBuildInputs = [ pkgs.imagemagick ]; } "magick -size 1600x1200 gradient:sienna-skyblue $out";
  # Reason: MPEG-4 in AVI, which no browser plays, so Immich has to make a copy that one can
  video = pkgs.runCommand "party.avi" { nativeBuildInputs = [ pkgs.ffmpeg-headless ]; }
    "ffmpeg -loglevel error -f lavfi -i testsrc=duration=2:size=320x240:rate=10 -c:v mpeg4 -f avi $out";
in
{
  name = "immich";

  nodes = lan.nodes // {
    home = {
      imports = [ lan.nodes.home server ];
      # Reason: so the test can knock from outside while Immich runs and the owner's account doesn't exist yet
      systemd.services.owner-accounts.wantedBy = lib.mkForce [ ];
    };
    new = server;
    # A storage service that isn't ours. It also plays model-router
    storage = {
      networking.firewall.allowedTCPPorts = [ 9000 9001 ];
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

    API = "https://immich.example.org/api"
    LOCAL = "http://127.0.0.1:${toString cfg.immich.port}/api"
    CURL = "curl -sS --cacert /tmp/ca.pem"  # the phone's, which trusts the home's certificates
    TAKEN = "-F fileCreatedAt=2026-12-24T09:00:00Z -F fileModifiedAt=2026-12-24T09:00:00Z"

    def sign_in(where, curl: str, api: str, password: str) -> str:
        """The owner's sign-in name is their login at the home's domain"""
        body = json.dumps({"email": "ada@example.org", "password": password})
        token = json.loads(where.succeed(f"{curl} --fail --json '{body}' {api}/auth/login"))["accessToken"]
        return f"-H 'Authorization: Bearer {token}'"

    def upload(auth: str, file: str) -> str:
        answer = json.loads(phone.succeed(f"{CURL} --fail {auth} -F assetData=@{file} {TAKEN} {API}/assets"))
        assert answer["status"] == "created", answer
        return answer["id"]

    def plays(curl: str, auth: str, api: str, video: str) -> str:
        """What a browser gets to play: an MP4 says ftyp from its fifth byte, the AVI says RIFF at its first"""
        return f"test $({curl} --fail {auth} {api}/assets/{video}/video/playback | head -c 8 | tail -c 4) = ftyp"

    def put_in(auth: str) -> tuple[str, str]:
        """A photo and a video, until the app shows their thumbnails and a browser can play the video"""
        photo, video = upload(auth, "${photo}"), upload(auth, "${video}")
        for asset in [photo, video]:
            phone.wait_until_succeeds(f"{CURL} --fail {auth} -o /dev/null {API}/assets/{asset}/thumbnail", timeout=300)
        phone.wait_until_succeeds(plays(CURL, auth, API, video), timeout=300)
        return photo, video

    def shut() -> None:
        """Both doors that work while Immich has no admin get Caddy's 503 from outside, and Immich still has none"""
        home.wait_until_succeeds(f"curl -sS --fail {LOCAL}/server/ping", timeout=600)
        phone.wait_until_succeeds(f"{CURL} -o /dev/null https://immich.example.org/", timeout=120)
        eve = json.dumps({"email": "eve@example.org", "password": "eve-was-here", "name": "Eve"})
        for door in ["auth/admin-sign-up", "admin/database-backups/start-restore"]:
            code = phone.succeed(f"{CURL} -o /dev/null -w '%{{http_code}}' --json '{eve}' {API}/{door}")
            assert code == "503", f"{door} answered {code}"
        assert json.loads(home.succeed(f"curl -sS --fail {LOCAL}/server/config"))["isInitialized"] is False

    for machine in [acme, phone, storage, home]:
        machine.start()
    ${lan.ca}
    storage.wait_for_open_port(9001)

    with subtest("nobody outside can make themselves Immich's admin before the home has made the owner's account"):
        shut()

    with subtest("the owner signs in with the home's one password, and a photo and a video go in"):
        home.succeed("systemctl start owner-accounts.service", timeout=900)
        password = home.succeed("cat /var/lib/otium/password").strip()
        put_in(sign_in(phone, CURL, API, password))

    with subtest("a password and an address changed inside Immich go back to the home's, and nobody is signed out"):
        auth = sign_in(phone, CURL, API, password)
        own = json.dumps({"password": password, "newPassword": "my own words"})
        change = f"{CURL} --fail -o /dev/null {auth} --json '{own}' {API}/auth/change-password && {CURL} --fail -o /dev/null {auth} -X PUT --json '{{\"email\": \"me@example.com\"}}' {API}/users/me"
        phone.succeed(change)
        home.succeed("systemctl restart owner-accounts.service", timeout=900)
        sign_in(phone, CURL, API, password)
        phone.succeed(change)

    with subtest("a lost phone is out of Immich, also right after such a change, and the home's new password opens it"):
        print(home.succeed("otium-phone sign-out", timeout=600))
        assert phone.succeed(f"{CURL} -o /dev/null -w '%{{http_code}}' {auth} {API}/users/me") == "401"
        password, old = home.succeed("cat /var/lib/otium/password").strip(), password
        assert password != old
        sign_in(phone, CURL, API, password)

    with subtest("after a restart, Immich with its files but an empty database is shut until the home has made the account"):
        home.succeed("systemctl stop docker-immich.service", "runuser -u postgres -- dropdb --force immich")
        home.shutdown()
        home.start()
        home.succeed("find /var/lib/immich/data/upload -type f -name '*.jpg' | grep -q .")
        shut()
        home.succeed("systemctl start owner-accounts.service", timeout=900)
        photo, video = put_in(sign_in(phone, CURL, API, password))

    with subtest("a new server and the recovery sheet bring both back as they were"):
        home.succeed("printf 'key-id\nkey-secret\n' | otium-backup use s3 http://storage:9001 homes")
        home.succeed("otium-backup now", timeout=900)
        home.wait_until_succeeds("otium-backup status | grep 'Photos: all backed up 20'", timeout=600)
        sheet = home.succeed("otium-backup sheet")
        home.crash()
        new.start()
        new.wait_for_unit("multi-user.target", timeout=600)
        new.succeed(f"cat > /tmp/sheet <<'E'\n{sheet}E", "otium-backup restore < /tmp/sheet")
        new.wait_until_succeeds("test -e /var/lib/otium/home.json", timeout=900)
        storage.succeed("tc qdisc add dev eth1 root tbf rate 1mbit burst 64kbit latency 400ms")
        new.wait_for_unit("owner-accounts.service", timeout=900)
        # A new phone needs no photos to be set up. Immich learns the new password before it opens
        new.succeed("otium-phone sign-out", timeout=300)
        new.succeed("test -e /var/lib/otium-backup/photos-coming")
        # That phone gets nothing about Immich until it's open, or it would be refused with a password that's right
        new.wait_for_unit("signup.service")
        new.fail("grep immich_password /run/signup/settings.json")
        storage.succeed("tc qdisc del dev eth1 root")
        new.wait_until_succeeds("test -e /run/otium-immich-made", timeout=900)
        new.wait_until_succeeds("grep immich_password /run/signup/settings.json", timeout=60)
        auth = sign_in(new, "curl -sS", LOCAL, new.succeed("cat /var/lib/otium/password").strip())
        # Reason: at once, with no waiting: a restored home has them, it doesn't make them again
        for asset in [photo, video]:
            new.succeed(f"curl -sS --fail {auth} -o /dev/null {LOCAL}/assets/{asset}/thumbnail")
        new.succeed(plays("curl -sS", auth, LOCAL, video))
        original = new.succeed(f"curl -sS --fail {auth} {LOCAL}/assets/{photo}/original | sha256sum").split()[0]
        assert original == new.succeed("sha256sum ${photo}").split()[0]
  '';
}
