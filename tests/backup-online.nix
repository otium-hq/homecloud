# The owner sets up the backup from their phone with nothing but the home's password and Backblaze's master key, and nobody
# finds that key afterwards. Then someone with full control of the server deletes the backup, and it can still be brought back.
{ pkgs, lib, ... }:
let
  cfg = import ../cfg.nix;
  lan = import ./lan.nix { inherit pkgs; sites = [ "openclaw" ]; };
  # Backblaze's names, with a certificate of our own
  names = [ "api.backblazeb2.com" "api004.backblazeb2.com" "s3.us-west-004.backblazeb2.com" ];
  cert = pkgs.runCommand "backblaze-cert" { nativeBuildInputs = [ pkgs.openssl ]; } ''
    mkdir $out
    openssl req -x509 -newkey rsa:2048 -nodes -days 36500 -subj /CN=backblazeb2.com \
      -addext subjectAltName=${lib.concatMapStringsSep "," (name: "DNS:${name}") names} -keyout $out/key.pem -out $out/cert.pem
  '';
  knowsBackblaze = { nodes, ... }: {
    networking.hosts.${nodes.backblaze.networking.primaryIPAddress} = names;
    security.pki.certificateFiles = [ "${cert}/cert.pem" ];
    environment.systemPackages = [ pkgs.rclone pkgs.restic ];
  };
  # Looks at what every program was started with. The brackets keep it from finding itself
  nosy = pkgs.writeShellScript "nosy" ''
    while :; do cat /proc/[0-9]*/{cmdline,environ}; done 2> /dev/null | tr '\0' '\n' | grep --line-buffered 'master[-]key\|b2_create[_]key' > /var/lib/nosy
  '';
  # The way back is the one in the readme, line for line
  readme = pkgs.runCommand "way-back" { } ''
    sed -n '/^when=/,/^```/p' ${../readme.md} | grep -v '^```' | sed 's|^when=[^ ]* drive=[^ ]*|: "$when" "$drive"|' > $out
    grep -q "rclone copy" $out
  '';
in
{
  name = "backup-online";

  nodes = {
    inherit (lan.nodes) acme;
    home = {
      imports = [ lan.nodes.home knowsBackblaze ../server/agent-door.nix ../server/backup-door.nix ../server/sign-out.nix ];
      environment.systemPackages = [ pkgs.socat ];
      virtualisation = { memorySize = 6144; cores = 4; diskSize = 30720; };
    };
    phone.imports = [ lan.nodes.phone knowsBackblaze ]; # and any computer, for the way back
    backblaze = {
      networking.firewall.allowedTCPPorts = [ 443 ];
      services.caddy = {
        enable = true;
        virtualHosts = lib.genAttrs names (name: {
          extraConfig = "tls ${cert}/cert.pem ${cert}/key.pem\nreverse_proxy 127.0.0.1:${if lib.hasPrefix "s3" name then "7070" else "7071"}";
        });
      };
      systemd.services.s3 = {
        wantedBy = [ "multi-user.target" ];
        serviceConfig = {
          StateDirectory = [ "s3/files" "s3/versions" "s3/keys" ];
          ExecStart = "${lib.getExe pkgs.versitygw} --access root --secret root-secret --region us-west-004 --port 127.0.0.1:7070 --iam-dir /var/lib/s3/keys posix --versioning-dir /var/lib/s3/versions /var/lib/s3/files";
        };
      };
      systemd.services.api = {
        wantedBy = [ "multi-user.target" ];
        path = [ pkgs.curl pkgs.versitygw ];
        serviceConfig.ExecStart = "${lib.getExe pkgs.nodejs} ${./backblaze.mjs}";
      };
    };
  };

  testScript = ''
    import json
    import re
    import shlex
    from html import unescape

    MATRIX = "http://127.0.0.1:${toString cfg.synapse.port}/_matrix/client/v3"
    VALUES = "/var/lib/otium-copy/otium/home.json"

    def page(path: str = "", **form: str) -> str:
        """The backup page on the owner's phone."""
        fields = "".join(f" --data-urlencode {shlex.quote(f'{name}={value}')}" for name, value in form.items())
        return unescape(phone.succeed(f"curl -sS --fail -L --cacert /tmp/ca.pem -b /tmp/jar -c /tmp/jar https://openclaw.example.org/backup{path}{fields}", timeout=300))

    def with_sheet(command: str) -> str:
        return f"set -a; . /tmp/sheet; HOME=/root; {command}"

    start_all()
    ${lan.ca}
    backblaze.wait_for_open_port(443)
    home.wait_for_unit("owner-accounts.service", timeout=600)
    home.wait_for_unit("docker-openclaw.service", timeout=600)
    password = home.succeed("cat /var/lib/otium/password").strip()

    with subtest("an agent hears the link, and it opens with the home's password"):
        answer = home.succeed("echo status | socat -t 60 - UNIX-CONNECT:/run/agent-door/ask")
        assert "https://openclaw.example.org/backup" in answer, answer
        phone.wait_until_succeeds("curl -sS --fail --cacert /tmp/ca.pem https://openclaw.example.org/backup/sign-in", timeout=120)
        assert 'type="password"' in page()
        assert 'name="master_key"' in page("/sign-in", password=password)

    with subtest("a wrong key, or one that isn't the master key, changes nothing"):
        assert "The storage service refused the key" in page("/backblaze", master_id="master-id", master_key="wrong")
        assert "it has to be the master key" in page("/backblaze", master_id="small-id", master_key="small-key")
        home.fail("test -e /var/lib/otium-backup/sheet")

    with subtest("the master key gives the home its own storage and the owner the sheet, and is nowhere afterwards"):
        home.succeed("systemd-run --unit nosy --setenv PATH ${nosy}")
        answer = page("/backblaze", master_id="master-id", master_key="master-key\n")
        sheet = home.succeed("otium-backup sheet")
        assert "".join(sheet.split()) == "".join("".join(re.findall("<code>(.+?)</code>", answer)).split()) != "", answer
        assert "s3.us-west-004.backblazeb2.com/otium-" in sheet and "AWS_ACCESS_KEY_ID=home-id" in sheet, sheet
        home.succeed("systemctl stop nosy", "grep b2_create_key /var/lib/nosy")  # it did look
        home.fail("grep master-key /var/lib/nosy")
        home.fail("journalctl -o cat | grep -F -e master-key -e signed-in-as")
        found = home.succeed("grep -rFl -e master-key -e signed-in-as / --exclude-dir={dev,docker,nix,proc,sys} 2> /dev/null || true", timeout=300)
        assert found == "", found
        rule = '"fileNamePrefix":"","daysFromHidingToDeleting":30,"daysFromUploadingToHiding":null'
        assert rule in re.sub(r"\s", "", backblaze.succeed("journalctl -o cat -u api"))

    with subtest("the owner hears in chat where it goes now"):
        login = json.dumps({"type": "m.login.password", "identifier": {"type": "m.id.user", "user": "ada"}, "password": password})
        token = json.loads(home.succeed(f"curl -sS --fail --json '{login}' {MATRIX}/login"))["access_token"]
        home.wait_until_succeeds(f"curl -sS --fail -H 'Authorization: Bearer {token}' {MATRIX}/sync | grep 'backup now goes to s3.us-west-004.backblazeb2.com'", timeout=60)

    with subtest("backing up and clearing out old copies works with the home's own key"):
        home.succeed("otium-backup now", timeout=600)
        home.succeed(f"cat > /tmp/sheet <<'E'\n{sheet}E")
        home.succeed(with_sheet("for i in 1 2; do date +%N > /tmp/thing; restic backup /tmp/thing; done; restic forget --path /tmp/thing --keep-last 1 --prune"), timeout=300)
        assert len(json.loads(home.succeed(with_sheet("restic snapshots --path /tmp/thing --json")))) == 1
        home.succeed("otium-backup now", timeout=600)  # so the newest one is the home's
        assert backblaze.succeed("find /var/lib/s3/versions -type f | wc -l").strip() != "0"  # what's cleared out is still there
        home.succeed(with_sheet("restic check --read-data"), timeout=300)
        values = home.succeed(f"cat {VALUES}")

    with subtest("someone who has the server overwrites and deletes everything, but nothing for good"):
        when = home.succeed("sleep 2; date -u +%FT%TZ; sleep 2").strip()
        home.succeed("systemctl stop restic-backups-home.timer")
        attack = with_sheet("export RCLONE_S3_PROVIDER=Other RCLONE_S3_ENV_AUTH=true RCLONE_S3_REGION=us-west-004 RCLONE_S3_NO_CHECK_BUCKET=true"
                            " RCLONE_S3_ENDPOINT=s3.us-west-004.backblazeb2.com there=:s3:''${RESTIC_REPOSITORY##*/}; ")
        home.succeed(attack + "rclone lsf -R --files-only $there | while read -r file; do echo rubbish | rclone rcat $there/$file; done", timeout=300)
        assert home.succeed(attack + "rclone cat $there/config") == "rubbish\n"
        home.succeed(attack + "rclone delete $there")
        assert home.succeed(attack + "rclone lsf -R --files-only $there") == ""
        refused = home.fail(attack + "rclone --s3-versions delete $there 2>&1", timeout=300)
        assert "AccessDenied" in refused, refused
        assert "AccessDenied" in home.succeed(attack + "rclone backend versioning $there Suspended 2>&1 || true")
        home.fail(with_sheet("restic snapshots"))

    with subtest("the sheet and the readme bring back the backup as it was before"):
        phone.succeed(f"cat > /tmp/sheet <<'E'\n{sheet}E")
        phone.succeed(f"cd /tmp && when={when} drive=/tmp/drive bash -eu ${readme}", timeout=300)
        assert phone.succeed(with_sheet(f"restic -r /tmp/drive/otium-backup --no-lock dump latest {VALUES}")) == values
  '';
}
