# wger's phone app: what the scale and the cuff measured is on the phone at once, and what the owner types in without a
# connection reaches the home, whatever happens in between. tests/wger-phone plays the app.
{ pkgs, lib, ... }:
let
  lan = import ./lan.nix { inherit pkgs; sites = [ "wger" ]; };
  phone = pkgs.runCommand "wger-phone" { } ''
    mkdir $out
    cp ${./wger-phone/phone.mjs} $out/phone.mjs
    ln -s ${pkgs.importNpmLock.buildNodeModules { npmRoot = ./wger-phone; inherit (pkgs) nodejs; }}/node_modules $out/
  '';
in
{
  name = "wger-sync";
  nodes = lan.nodes // {
    home = {
      imports = [ lan.nodes.home ../server/wger-sync.nix ];
      environment.systemPackages = [ (pkgs.callPackage ../server/put-back.nix { inherit (pkgs) postgresql; }) ];
      services.postgresql.settings.max_slot_wal_keep_size = lib.mkForce "64MB"; # to get there quickly
      virtualisation = { memorySize = 3072; diskSize = 10240; cores = 3; };
    };
  };

  testScript = ''
    import json, re

    ACCOUNT = "${lib.getExe (pkgs.callPackage ../server/wger-account.nix { })}"
    API = "https://wger.example.org/api/v2"
    FIRST, SECOND = "correct horse battery", "staple paper twelve"
    password = FIRST

    def account(command: str) -> None:
        home.succeed(f"echo '{password}' | TZ=Europe/Madrid {ACCOUNT} {command}")

    def app(action: str, settings: str = "") -> str:
        return (f"NODE_EXTRA_CA_CERTS=/tmp/ca.pem WGER=https://wger.example.org OWNER=ada PASSWORD='{password}' {settings} "
                f"${lib.getExe pkgs.nodejs} --no-warnings ${phone}/phone.mjs /tmp/app.db {action}")

    def on_phone(action: str) -> list[float]:
        return [reading["value"] for reading in json.loads(phone.succeed(app(action)).splitlines()[-1])]

    def measured(day: int, **metrics: float) -> None:
        """What a scale or a cuff sends to the home."""
        body = {"device_id": "scale", "source": "ble", "recorded_at": f"2026-12-{day}T12:00:00Z",
                "metrics": [{"key": key, "value": value, "unit": "kg" if key == "body_weight" else "mmHg"} for key, value in metrics.items()]}
        token = home.succeed("cat /var/lib/otium/wger/ada.token").strip()
        phone.succeed(f"curl -sS --fail --cacert /tmp/ca.pem -H 'Authorization: Token {token}' --json '{json.dumps(body)}' {API}/measurement/ingest/")

    def sql(query: str, database: str = "wger") -> str:
        return home.succeed(f"runuser -u postgres -- psql {database} -Atc \"{query}\"").strip()

    def at_home(value: float) -> int:
        return int(sql(f"select count(*) from measurements_measurement where value = {value}"))

    start_all()
    ${lan.ca}
    phone.wait_until_succeeds(f"curl -sS --fail --cacert /tmp/ca.pem {API}/version/", timeout=600)
    account("create ada 'Ada Lovelace'")

    with subtest("the phone shows what the scale and the cuff measured, while the app is open"):
        assert on_phone("see") == []
        phone.succeed(f"systemd-run --unit=open-app sh -c \"{app('see 81.4 122 78')} > /tmp/open-app\"")
        phone.sleep(5)
        measured(16, body_weight=81.4)
        measured(16, blood_pressure_systolic=122, blood_pressure_diastolic=78)
        phone.wait_until_succeeds("grep 122 /tmp/open-app", timeout=20)

    with subtest("a weight typed in without a connection reaches the home once, also when the app dies halfway through sending it"):
        on_phone("write body_weight 80.9")
        assert at_home(80.9) == 0
        phone.fail(app("see", "CUT_OFF=yes"))
        assert at_home(80.9) == 1
        assert on_phone("see 80.9").count(80.9) == 1
        assert at_home(80.9) == 1

    with subtest("a phone that's signed out keeps what it hasn't sent, and sends it after the next sign-in"):
        on_phone("write body_weight 80.7")
        password = SECOND
        account("new-password ada")
        password = FIRST
        assert "signed out" in phone.fail(app("see") + " 2>&1")
        assert at_home(80.7) == 0
        password = SECOND
        assert 80.7 in on_phone("see 80.7")
        assert at_home(80.7) == 1

    with subtest("the service was off for so long that it lost its place: it starts over, and nothing is missing on either side"):
        home.succeed("systemctl stop docker-wger-sync.service")
        measured(18, body_weight=80.5)
        on_phone("write body_weight 80.3")
        for _ in range(3):
            sql("create table filler as select repeat(md5(g::text), 40) from generate_series(1, 60000) g")
            sql("drop table filler")
            sql("checkpoint")
        assert sql("select wal_status from pg_replication_slots") == "lost"
        home.succeed("systemctl start docker-wger-sync.service")
        on_phone("see 80.5 80.3")
        assert at_home(80.3) == 1

    with subtest("after a restore the phone has what the home has, and still sends what was waiting"):
        for typed, new_server in ((79.8, False), (79.6, True)):
            home.succeed("mkdir -p /var/new/var/lib/otium-copy", "runuser -u postgres -- pg_dump -Fc wger > /var/new/var/lib/otium-copy/wger.dump")
            measured(20, body_weight=79.0)
            on_phone("see 79.0")
            on_phone(f"write body_weight {typed}")
            home.succeed("systemctl stop docker-wger-sync.service docker-wger.service")
            if new_server:
                home.succeed("runuser -u postgres -- dropdb wger_sync", "runuser -u postgres -- createdb --owner=wger_sync wger_sync")
            home.succeed("otium-put-back /var/new", "systemctl start docker-wger.service docker-wger-sync.service")
            readings = on_phone(f"see {typed}")
            assert 79.0 not in readings and 81.4 in readings, readings
            assert at_home(typed) == 1

    with subtest("it knows every table that wger's list for the phones names"):
        rules = [line for line in home.succeed("docker exec wger-sync cat /config/sync_rules.yaml").splitlines() if not line.strip().startswith("#")]
        named = set(re.findall(r"\b(?:FROM|JOIN)\s+(\w+)", "\n".join(rules)))
        published = set(sql("select tablename from pg_publication_tables where pubname = 'powersync'").split())
        assert len(named) > 20 and named <= published, named - published

    with subtest("it can't open another app's database, and nobody reaches it past Caddy"):
        uri = home.succeed("grep -oP '(?<=PS_DATABASE_URI=).*' /run/otium-wger-sync/env").strip()
        home.succeed(f"psql '{uri}' -c 'select 1'")
        home.fail(f"psql '{uri.removesuffix('wger')}postgres' -c 'select 1'")
        phone.fail("curl -sS -m 5 http://wger.example.org:${toString (import ../cfg.nix).wgerSync.port}/probes/liveness")

    print(home.succeed("docker stats --no-stream --format '{{.Name}} {{.MemUsage}}'"))
  '';
}
