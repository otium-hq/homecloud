# What update-broken.nix and update-lost-phone.nix share, on top of update-homes.nix: apps that can break, and phones.
{ pkgs, lib }:
let
  cfg = import ../cfg.nix;
  homes = import ./update-homes.nix { inherit pkgs lib; };
in
{
  inherit (homes) platform;

  # The app breaks when its file is there, until the file is gone or a release comes without this
  breaks = app: { systemd.services."docker-${app}".serviceConfig.ExecStartPre = lib.mkBefore [ "${pkgs.coreutils}/bin/test ! -e /var/${app}-broken" ]; };
  home = release: {
    imports = [ (homes.home release) ];
    otium.update.patience = 300;
    otium.openclaw.model = { baseUrl = "http://127.0.0.1:1/v1"; name = "never-asked"; }; # without one it takes no reminders
  };

  script = homes.script + ''
    TOKEN = json.load(open("${pkgs.callPackage ./home.nix { }}"))["enrol_token"]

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
            "health": f"-H 'Authorization: Token {phone['wger_token']}' http://127.0.0.1:${toString cfg.wger.port}/api/v2/weightentry/",
        }
        return {app for app, what in tries.items() if home.execute(f"curl -sS --fail --max-time 20 -o /dev/null {what}")[0] == 0}

    EVERYTHING = {"notifications", "chat", "documents", "calendar", "health"}

    agents_answer()
    phone = phone_signs_up(TOKEN, "1")
    assert gets_into(phone) == EVERYTHING
  '';
}
