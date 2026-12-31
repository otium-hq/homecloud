# A phone sends Paperless a scanned page and finds it by a word on it, it's still there after a reboot, and a new
# password signs a lost phone out, its app token included.
{ pkgs, ... }:
let
  lan = import ./lan.nix { inherit pkgs; sites = [ "paperless" ]; };
  # A picture of text, as a scanner makes, so finding it proves the text was read
  scan = pkgs.runCommand "scan.pdf" { nativeBuildInputs = [ pkgs.imagemagick ]; } ''
    magick -size 1240x600 -density 150 -font ${pkgs.dejavu_fonts}/share/fonts/truetype/DejaVuSans.ttf -pointsize 32 \
      -gravity center label:'Invoice for one zeppelin' pdf:$out
  '';
in
{
  name = "paperless";
  nodes = lan.nodes // {
    home = {
      imports = [ lan.nodes.home ../server/paperless.nix ];
      virtualisation = { memorySize = 3072; diskSize = 10240; cores = 3; };
    };
  };

  testScript = ''
    import json

    ACCOUNT = "${pkgs.callPackage ../server/paperless-account.nix { }}/bin/otium-paperless-account"
    API = "https://paperless.example.org/api"
    CURL = "curl -sS --cacert /tmp/ca.pem"
    READY = f"{CURL} --fail https://paperless.example.org/accounts/login/"

    def password() -> str:
        return home.succeed("cat /var/lib/otium/paperless/ada").strip()

    def app_token() -> str:
        """What sign-up hands the phone."""
        return home.succeed("cat /var/lib/otium/paperless/ada.token").strip()

    def sign_in(secret: str) -> dict:
        body = json.dumps({"username": "ada", "password": secret})
        return json.loads(phone.succeed(f"{CURL} --json '{body}' {API}/token/"))

    def find(token: str) -> str:
        return phone.succeed(f"{CURL} -H 'Authorization: Token {token}' '{API}/documents/?query=zeppelin'")

    start_all()
    ${lan.ca}
    phone.wait_until_succeeds(READY, timeout=400)
    home.succeed(f"{ACCOUNT} create ada 'Ada Lovelace'")
    token = app_token()

    with subtest("a scanned page is read and found by a word on it"):
        phone.succeed(
            f"{CURL} --fail -H 'Authorization: Token {token}' -F document=@${scan} {API}/documents/post_document/"
        )
        phone.wait_until_succeeds(
            f"{CURL} -H 'Authorization: Token {token}' '{API}/documents/?query=zeppelin' | grep '\"count\":1'", timeout=120
        )

    with subtest("it's still there after a reboot, and the phone is still signed in"):
        # The owner had changed the password in Paperless
        home.succeed("docker exec -u $(id -u paperless) paperless python3 manage.py shell -c \"from django.contrib.auth.models import User; user = User.objects.get(username='ada'); user.set_password('my own words'); user.save()\"")
        assert "token" not in sign_in(password())
        home.shutdown()
        home.start()
        phone.wait_until_succeeds(READY, timeout=200)
        home.succeed(f"{ACCOUNT} create ada 'Ada Lovelace'")  # as every boot does
        assert app_token() == token and "token" in sign_in(password())
        assert '"count":1' in find(token)

    with subtest("a new password signs the lost phone out, and the new phone has the documents"):
        old = password()
        home.succeed(f"{ACCOUNT} new-password ada")
        assert "Invalid token" in find(token)
        assert "token" not in sign_in(old)
        assert '"count":1' in find(app_token())
  '';
}
