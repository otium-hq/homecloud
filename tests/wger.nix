# The scale, the cuff and the watch send the owner's readings to wger, only the owner sees them, they're still there after
# a reboot, and a new password signs a lost phone out. Nobody gets in with the password every new wger has. It knows the basic foods
# without internet.
{ pkgs, lib, ... }:
let
  lan = import ./lan.nix { inherit pkgs; sites = [ "wger" ]; };
in
{
  name = "wger";
  nodes = lan.nodes // {
    home = {
      imports = [ lan.nodes.home ../server/wger-food.nix ];
      virtualisation = { memorySize = 3072; diskSize = 10240; cores = 3; };
    };
  };

  testScript = ''
    import json

    ACCOUNT = "${lib.getExe (pkgs.callPackage ../server/wger-account.nix { })}"
    API = "https://wger.example.org/api/v2"
    CURL = "curl -sS --cacert /tmp/ca.pem"
    FIRST, SECOND = "correct horse battery", "staple ünd paper: 12"
    READY = f"{CURL} --fail -o /dev/null {API}/version/"

    def call(method: str, path: str, token: str, body: dict | None = None) -> dict:
        data = "" if body is None else f"--json '{json.dumps(body)}'"
        return json.loads(phone.succeed(f"{CURL} -X {method} -H 'Authorization: Token {token}' {data} '{API}/{path}'"))

    def app_token() -> str:
        """What the phone, the watch and Atlas sign in with."""
        return home.succeed("cat /var/lib/otium/wger/ada.token").strip()

    def signs_in(user: str, secret: str) -> bool:
        """Like a person in a browser: wger sends them on when the password is right, and shows its form again when it isn't."""
        phone.succeed(f"rm -f /tmp/jar; {CURL} --fail -c /tmp/jar -o /dev/null https://wger.example.org/en/user/login")
        form = "-b /tmp/jar -c /tmp/jar -e https://wger.example.org/ --data-urlencode csrfmiddlewaretoken=$(awk '/csrftoken/ {print $7}' /tmp/jar)"
        fields = "--data-urlencode login=" + user + " --data-urlencode username=" + user + f" --data-urlencode 'password={secret}'"
        phone.succeed(f"{CURL} {form} {fields} -L -o /dev/null https://wger.example.org/en/user/login")
        return "sessionid" in phone.succeed("cat /tmp/jar")

    def account(command: str, secret: str, zone: str = "America/Chicago") -> None:
        home.succeed(f"echo '{secret}' | TZ={zone} {ACCOUNT} {command}")

    def weights(token: str) -> list[str]:
        return [row["weight"] for row in call("GET", "weightentry/", token)["results"]]

    start_all()
    ${lan.ca}
    phone.wait_until_succeeds(READY, timeout=600)
    account("create ada 'Ada Lovelace'", FIRST)
    token = app_token()

    with subtest("readings from the scale, the cuff and the watch arrive"):
        for device, metrics in {
            "renpho-scale": [("body_weight", 81.4, "kg")],
            "ad-cuff": [("blood_pressure_systolic", 122, "mmHg"), ("blood_pressure_diastolic", 78, "mmHg")],
            "galaxy-watch": [("hrv", 48, "ms")],
        }.items():
            rows = call("POST", "measurement/ingest/", token, {
                "device_id": device, "source": "ble", "recorded_at": "2026-12-16T12:00:00Z",
                "metrics": [{"key": key, "value": value, "unit": unit} for key, value, unit in metrics],
            })
            assert [row["status"] for row in rows] == ["created"] * len(metrics), rows
        assert weights(token)[0].startswith("179.4"), weights(token)  # the same weight, in an American's pounds

    with subtest("a home in Spain counts in kilos, and a scale's kilos stay kilos in both"):
        account("create eva 'Eva Luna'", SECOND, "Europe/Madrid")
        spanish = home.succeed("cat /var/lib/otium/wger/eva.token").strip()
        call("POST", "measurement/ingest/", spanish, {"device_id": "renpho-scale", "source": "ble",
            "recorded_at": "2026-12-16T12:00:00Z", "metrics": [{"key": "body_weight", "value": 81.4, "unit": "kg"}]})
        assert weights(spanish) == ["81.40"], weights(spanish)
        stored = home.succeed("runuser -u postgres -- psql wger -Atc \"select value::numeric(6,2), extra_data->>'unit' from measurements_measurement where extra_data->>'unit' in ('kg', 'lb')\"")
        assert stored.split() == ["81.40|kg"] * 2, stored

    with subtest("the owner signs in, and sees a page with its pictures and styles"):
        assert signs_in("ada", FIRST)
        page = phone.succeed(f"{CURL} --fail -L https://wger.example.org/en/user/login")
        styles = [part.split('"')[0] for part in page.split('href="')[1:] if ".css" in part.split('"')[0]]
        assert styles, page[:2000]
        phone.succeed(f"{CURL} --fail -o /dev/null https://wger.example.org{styles[0]}")

    with subtest("nobody else gets in"):
        assert not signs_in("admin", "adminadmin")
        assert not signs_in("ada", "adminadmin")
        for path in ["en/user/registration", "en/user/demo-entries"]:
            phone.succeed(f"rm -f /tmp/jar; {CURL} -L -c /tmp/jar -o /dev/null https://wger.example.org/{path}")
            assert "sessionid" not in phone.succeed("cat /tmp/jar")
        assert "detail" in call("GET", "weightentry/", "0" * 40)

    with subtest("a new home without internet knows an apple, and says plainly that it doesn't know a barcode"):
        home.wait_until_succeeds("test -s /var/lib/wger/foods", timeout=900)
        found = call("GET", "ingredientinfo/?name__search=apple&limit=20", token)["results"]
        assert any(food["name"].startswith("Apples, Raw") for food in found), found
        assert call("GET", "ingredientinfo/?code=5449000000996", token)["count"] == 0
        count = home.succeed("runuser -u postgres -- psql wger -Atc 'select count(*) from nutrition_ingredient'").strip()
        assert count == "7792", count  # of 7,793: wger's importer can't read the file's last line, a goat meat
        print("FOODS", home.succeed("journalctl -u wger-foods -o short-monotonic --no-pager | tail -n 6"))

    with subtest("everything is still there after a reboot, and the phone is still signed in"):
        home.shutdown()
        home.start()
        phone.wait_until_succeeds(READY, timeout=300)
        account("create ada 'Ada Lovelace'", "another one entirely")  # as every boot does
        assert app_token() == token
        assert call("GET", "weightentry/", token)["count"] == 1

    with subtest("a new password signs the lost phone out, and the new phone has the readings"):
        account("new-password ada", SECOND)
        assert "detail" in call("GET", "weightentry/", token)
        assert not signs_in("ada", FIRST)
        assert signs_in("ada", SECOND)
        assert call("GET", "weightentry/", app_token())["count"] == 1

    print(home.succeed("docker stats --no-stream --format '{{.Name}} {{.MemUsage}}'; docker image ls --format '{{.Repository}} {{.Size}}'"))
  '';
}
