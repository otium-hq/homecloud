# A phone finds its calendar and address book, saves an event and a contact, nobody else can read them, they're still
# there after a reboot, and a new password shuts the old one out at once.
{ pkgs, ... }:
let
  lan = import ./lan.nix { inherit pkgs; sites = [ "radicale" ]; };
  event = pkgs.writeText "event.ics" (builtins.replaceStrings [ "\n" ] [ "\r\n" ] ''
    BEGIN:VCALENDAR
    VERSION:2.0
    PRODID:test
    BEGIN:VEVENT
    UID:dentist
    DTSTAMP:20270101T000000Z
    DTSTART:20270105T150000Z
    SUMMARY:Dentist
    END:VEVENT
    END:VCALENDAR
  '');
  contact = pkgs.writeText "contact.vcf" (builtins.replaceStrings [ "\n" ] [ "\r\n" ] ''
    BEGIN:VCARD
    VERSION:3.0
    UID:grace
    FN:Grace Hopper
    N:Hopper;Grace;;;
    END:VCARD
  '');
in
{
  name = "radicale";
  nodes = lan.nodes // {
    home = {
      imports = [ lan.nodes.home ../server/radicale.nix ];
      virtualisation = { memorySize = 2048; diskSize = 4096; };
    };
  };

  testScript = ''
    ACCOUNT = "${pkgs.callPackage ../server/radicale-account.nix { }}/bin/otium-radicale-account"
    URL = "https://radicale.example.org"
    CURL = "curl -sS --cacert /tmp/ca.pem"
    READY = f"{CURL} --fail -o /dev/null {URL}/.web/"

    def sign_in(user: str) -> str:
        return f"-u {user}:" + home.succeed(f"cat /var/lib/otium/radicale/{user}").strip()

    def status(login: str, path: str) -> str:
        return phone.succeed(f"{CURL} {login} -o /dev/null -w '%{{http_code}}' {URL}/{path}")

    start_all()
    ${lan.ca}
    phone.wait_until_succeeds(READY, timeout=120)
    for user in ["ada", "bob"]:
        home.succeed(f"{ACCOUNT} create {user}")
    ada = sign_in("ada")

    with subtest("the phone finds a calendar and an address book"):
        found = phone.succeed(f"{CURL} --fail {ada} -X PROPFIND -H 'Depth: 1' {URL}/ada/")
        assert "/ada/calendar/" in found and "/ada/contacts/" in found, found
        assert "<C:calendar />" in found and "<CR:addressbook />" in found, found

    with subtest("it saves an event and a contact"):
        phone.succeed(f"{CURL} --fail {ada} -T ${event} -H 'Content-Type: text/calendar' {URL}/ada/calendar/dentist.ics")
        phone.succeed(f"{CURL} --fail {ada} -T ${contact} -H 'Content-Type: text/vcard' {URL}/ada/contacts/grace.vcf")
        assert "Dentist" in phone.succeed(f"{CURL} --fail {ada} {URL}/ada/calendar/dentist.ics")
        assert "Grace Hopper" in phone.succeed(f"{CURL} --fail {ada} {URL}/ada/contacts/grace.vcf")

    with subtest("nobody else can read them"):
        assert status(sign_in("bob"), "ada/calendar/dentist.ics") == "403"
        assert status("", "ada/calendar/dentist.ics") == "401"

    with subtest("they're still there after a reboot, with the same login"):
        home.shutdown()
        home.start()
        phone.wait_until_succeeds(READY, timeout=120)
        home.succeed(f"{ACCOUNT} create ada")  # as every boot does
        assert status(ada, "ada/calendar/dentist.ics") == "200"

    with subtest("a new password shuts the old one out at once, and only for that person"):
        bob = sign_in("bob")
        home.succeed(f"{ACCOUNT} new-password ada")
        assert status(ada, "ada/calendar/dentist.ics") == "401"
        assert status(sign_in("ada"), "ada/contacts/grace.vcf") == "200"
        assert status(bob, "bob/calendar/") != "401"
  '';
}
