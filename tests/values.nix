# The home's values: otium-check-home's verdicts, then the first-boot move with no file, a bad one and a good one.
{ pkgs, ... }:
{
  name = "values";

  nodes.machine = { config, pkgs, ... }: {
    imports = [ ../server/values.nix ];
    environment.systemPackages = [ (pkgs.callPackage ../server/check-home.nix { users = config.users.users; }) ];
    users.users.grace.isNormalUser = true; # a person's own user, as on the tower
    systemd.tmpfiles.rules = [ "d /boot 0700" ];
  };

  testScript = ''
    import json

    GOOD = json.load(open("${pkgs.callPackage ./home.nix { }}"))
    FLASHED = "/boot/otium-home.json"
    STORED = "/var/lib/otium/home.json"
    RELAY = "[Interface]\nPrivateKey = x\n[Peer]\nEndpoint = 192.0.2.1:51820\n"

    def put(path: str, text: str) -> None:
        machine.succeed(f"cat > {path} <<'EOF'\n{text}\nEOF")

    machine.wait_for_unit("multi-user.target")

    with subtest("the check passes good files"):
        for home in [GOOD, GOOD | {"relay_config": RELAY}, GOOD | {"time_zone": "Etc/UTC", "domain": "a-b.co.uk"},
                     GOOD | {"owner_login": "grace"}, GOOD | {"owner_login": "a2"},
                     {field: value for field, value in GOOD.items() if field != "ddns_password"}]:
            put("/tmp/home.json", json.dumps(home))
            machine.succeed("otium-check-home /tmp/home.json")

    with subtest("the check names each bad field and never prints a value"):
        for field, value in [
            ("domain", "not a domain"), ("domain", "example"), ("domain", "example.org\n"), ("owner_name", ""),
            ("enrol_token", 5), ("enrol_token", "x" * 31), ("ddns_password", "two\nlines"), ("router_ssh_key", "SENTINEL"),
            ("wifi_ssid", "x" * 33), ("wifi_password", "short"), ("wifi_password", "x" * 64),
            ("time_zone", "Mars/Olympus"), ("time_zone", "../../etc"), ("time_zone", "America"),
            ("relay_config", "SENTINEL"), ("relay_confg", RELAY), ("owner_name", None),
            ("owner_login", None), ("owner_login", "Ada"), ("owner_login", "ada-l"), ("owner_login", "7"), ("owner_login", "x" * 33),
            # reserved: an agent, the server's own, and a system user
            ("owner_login", "minerva"), ("owner_login", "frontdesk"), ("owner_login", "admin"), ("owner_login", "otium-server"),
            ("owner_login", "messagebus"),
        ]:
            home = GOOD | {field: value}
            if value is None:
                del home[field]
            put("/tmp/home.json", json.dumps(home))
            out = machine.fail("otium-check-home /tmp/home.json 2>&1")
            assert all(line.startswith(f"{field}: ") for line in out.splitlines()), f"{field}={value!r}: {out}"
            assert "SENTINEL" not in out and "secret" not in out, out
        put("/tmp/home.json", json.dumps(GOOD | {"domain": "x", "time_zone": "Mars/Olympus", "router_ssh_key": "x"}))
        out = machine.fail("otium-check-home /tmp/home.json 2>&1")
        assert [line.split(":")[0] for line in out.splitlines()] == ["domain", "time_zone", "router_ssh_key"], out
        for text in ["{", "[]", "", "{}{}"]:
            put("/tmp/home.json", text)
            machine.fail("otium-check-home /tmp/home.json")
        machine.fail("otium-check-home /tmp/none.json")

    with subtest("with no file it boots and says so on the screen"):
        machine.require_unit_state("home-values.service", "failed")
        machine.wait_until_tty_matches("1", "OTIUM setup problem")

    with subtest("a bad file stays where it is and its problem is on the screen"):
        put(FLASHED, json.dumps(GOOD | {"time_zone": "Mars/Olympus"}))
        machine.fail("systemctl restart home-values.service")
        machine.wait_until_tty_matches("1", "time_zone: not an IANA time zone")
        machine.succeed(f"test -e {FLASHED}")
        machine.fail(f"test -e {STORED}")

    with subtest("a power cut mid-move loses nothing, and one after it finds the values stored"):
        put(FLASHED, json.dumps(GOOD))
        put(f"{STORED}.tmp", '{"domain": "exam')
        machine.succeed("sync")
        for _ in range(2):
            machine.crash()
            machine.wait_for_unit("home-values.service")
            assert json.loads(machine.succeed(f"cat {STORED}")) == GOOD
            assert machine.succeed(f"stat -c '%a %U' {STORED}").strip() == "600 root"
            machine.fail(f"test -e {FLASHED}")
            assert machine.succeed("timedatectl show -P Timezone").strip() == GOOD["time_zone"]

    with subtest("a power cut between store and delete still ends with one copy"):
        machine.succeed(f"cp {STORED} {FLASHED}", "sync")
        machine.crash()
        machine.wait_for_unit("home-values.service")
        assert json.loads(machine.succeed(f"cat {STORED}")) == GOOD
        machine.fail(f"test -e {FLASHED}")

    with subtest("a stored time zone that no longer exists keeps nothing off"):
        put(STORED, json.dumps(GOOD | {"time_zone": "Mars/Olympus"}))
        machine.succeed("systemctl restart home-values.service", "journalctl -u home-values.service | grep 'time_zone: unknown'")
  '';
}
