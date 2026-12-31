# The owner keeps passwords for websites in the home's vault, with Bitwarden's own app as the judge. The home makes the
# account and later gives it a new password without losing a login, whatever happens in between. Nobody outside can lock
# the home out of it.
{ pkgs, lib, ... }:
let
  lan = import ./lan.nix { inherit pkgs; sites = [ "vault" ]; };
in
{
  name = "vault";

  nodes = lan.nodes // {
    home = {
      imports = [ lan.nodes.home ../server/vaultwarden.nix ];
      environment.systemPackages = [ (pkgs.callPackage ../server/vaultwarden-account.nix { }) ];
      virtualisation = { memorySize = 3072; cores = 4; diskSize = 8192; };
    };
    phone = {
      imports = [ lan.nodes.phone ];
      environment.systemPackages = [ pkgs.bitwarden-cli pkgs.jq ];
      environment.variables.NODE_EXTRA_CA_CERTS = "/tmp/ca.pem";
      virtualisation.memorySize = 2048;
    };
  };

  testScript = ''
    import json

    SAVED = "/var/lib/otium/vaultwarden"
    CURL = "curl -sS --cacert /tmp/ca.pem"
    LOGIN = {"name": "shop", "type": 1, "login": {"username": "ada", "password": "kept secret"}}


    def account(command: str, password: str = "", works: bool = True) -> None:
        """As owner-accounts.service and the sign-out run it"""
        run = home.succeed if works else home.fail
        run(f"set -a; . /run/otium/home.env; otium-vaultwarden-account {command} <<< '{password}'", timeout=120)


    def sql(query: str) -> str:
        return home.succeed(f"runuser -u postgres -- psql -d vaultwarden -Atc \"{query}\"").strip()


    def session(password: str) -> str:
        """Bitwarden's own app, signed in anew"""
        phone.execute("bw logout")
        return phone.succeed(f"bw login ada@example.org '{password}' --raw --nointeraction", timeout=60).strip()


    def opens(password: str) -> bool:
        """The password opens the vault, and the login in it is still readable"""
        return phone.succeed(f"bw get password shop --session '{session(password)}'", timeout=60).strip() == "kept secret"


    def refused(password: str) -> bool:
        phone.execute("bw logout")
        return "incorrect" in phone.fail(f"bw login ada@example.org '{password}' --raw --nointeraction 2>&1", timeout=60)


    start_all()
    ${lan.ca}
    home.wait_for_unit("docker-vaultwarden.service", timeout=300)
    home.wait_until_succeeds("curl -sS --fail http://127.0.0.1:${toString (import ../cfg.nix).vaultwarden.port}/alive", timeout=120)

    with subtest("it's shut until the home has made the account, and then the home's password opens it"):
        phone.wait_until_succeeds(f"{CURL} -o /dev/null https://vault.example.org/", timeout=120)
        assert phone.succeed(f"{CURL} -o /dev/null -w '%{{http_code}}' https://vault.example.org/alive") == "503"
        account("create ada 'Ada Lovelace'", "one two three")
        phone.succeed("bw config server https://vault.example.org")
        save = json.dumps(LOGIN)
        key = session("one two three")
        phone.succeed(f"bw get template item --session '{key}' | jq --argjson new '{save}' '. + $new' | bw encode | bw create item --session '{key}'", timeout=60)
        assert opens("one two three")

    with subtest("nobody outside can take the vault from the home: no new password, keys or second step, and no deleting"):
        shut = ["POST accounts/password", "POST accounts/kdf", "POST accounts/email", "POST accounts/delete", "DELETE accounts",
                "POST accounts/key-management/rotate-user-account-keys", "PUT two-factor/authenticator"]
        for method, place in [door.split() for door in shut]:
            answer = phone.succeed(f"{CURL} -X {method} --json '{{}}' -w ' %{{http_code}}' https://vault.example.org/api/{place}")
            assert answer.endswith(" 403") and "Your home" in answer, f"{place}: {answer}"
        code = phone.succeed(f"{CURL} --json '{{\"email\": \"eve@example.org\", \"name\": \"Eve\"}}' -o /dev/null -w '%{{http_code}}' https://vault.example.org/identity/accounts/register/send-verification-email")
        assert code == "403"
        assert opens("one two three")

    with subtest("a new password opens every login, and the old one nothing"):
        home.succeed(f"echo 'four five six' > {SAVED}/ada.new")
        account("new-password ada")
        assert opens("four five six") and refused("one two three")
        assert home.succeed(f"cd {SAVED}; echo *; cat ada").split("\n")[:2] == ["ada", "four five six"]

    with subtest("when the new password can't open everything, the old one goes on, and whoever is signed in keeps their logins"):
        home.succeed(f"echo 'seven eight nine' > {SAVED}/ada.new")
        laptop = session("four five six")
        stamp = sql("SELECT security_stamp FROM users")
        for damage, repair, untouched in [
            # No login can be read already, so it doesn't even start
            ("CREATE TABLE names AS SELECT uuid, name FROM ciphers; UPDATE ciphers SET name = 'broken'",
             "UPDATE ciphers c SET name = n.name FROM names n WHERE n.uuid = c.uuid; DROP TABLE names", True),
            # Vaultwarden takes the new password, but not the key that goes with it
            ("CREATE FUNCTION keep() RETURNS trigger LANGUAGE plpgsql AS 'BEGIN NEW.akey = OLD.akey; RETURN NEW; END'; CREATE TRIGGER keep BEFORE UPDATE ON users FOR EACH ROW EXECUTE FUNCTION keep()",
             "DROP TRIGGER keep ON users; DROP FUNCTION keep", False),
        ]:
            sql(damage)
            account("new-password ada", works=False)
            sql(repair)
            assert (sql("SELECT security_stamp FROM users") == stamp) == untouched
            # Shut, because a lost phone knows the old password
            assert phone.succeed(f"{CURL} -o /dev/null -w '%{{http_code}}' https://vault.example.org/alive") == "503"
            assert phone.succeed(f"bw get password shop --session '{laptop}'", timeout=60).strip() == "kept secret"
        home.succeed("install -m 644 /dev/null /run/otium-vault-open")
        assert opens("four five six") and refused("seven eight nine")

    with subtest("after a power cut between the new password and the look at a login, the next start finishes it, also with yet another password"):
        before = sql("SELECT row_to_json(u) FROM users u")
        account("create ada 'Ada Lovelace'", "four five six")
        assert opens("seven eight nine")
        # The state right after the change: the old account beside it, and both passwords still kept
        home.succeed(f"echo 'four five six' > {SAVED}/ada; echo 'seven eight nine' > {SAVED}/ada.new; cat > /tmp/before <<'E'\n{before}\nE")
        home.succeed("chmod 644 /tmp/before; runuser -u vaultwarden -- psql -d vaultwarden -v ON_ERROR_STOP=1 -v before=\"$(cat /tmp/before)\" -f ${pkgs.writeText "before.sql" "CREATE TABLE before_new_password AS SELECT * FROM json_populate_record(null::users, :'before');"}")
        home.succeed("sync") # as change_password does before it touches the vault
        home.crash()
        home.start()
        home.wait_until_succeeds("curl -sS --fail http://127.0.0.1:${toString (import ../cfg.nix).vaultwarden.port}/alive", timeout=300)
        account("create ada 'Ada Lovelace'", "four five six")
        assert opens("seven eight nine") and refused("four five six")
        assert sql("SELECT to_regclass('before_new_password') IS NULL") == "t"
        # The same moment again, but now another new phone comes first, with a password of its own
        home.succeed(f"cd {SAVED}; mv ada ada.tried; echo 'one two three' > ada; echo 'ten eleven twelve' > ada.new")
        account("create ada 'Ada Lovelace'", "one two three")
        assert opens("ten eleven twelve") and refused("seven eight nine")
        assert home.succeed(f"ls {SAVED}").split() == ["ada"]
  '';
}
