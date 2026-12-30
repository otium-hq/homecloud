# Caddy learns the home's domain from its values, gets a certificate from a local ACME server and serves a site;
# with no values it stays off.
{ pkgs, ... }:
let
  lan = import ./lan.nix { inherit pkgs; sites = [ "hello" ]; };
  site = {
    imports = [ ../server/caddy.nix ../server/values.nix ];
    services.caddy.virtualHosts."hello.{$DOMAIN}".extraConfig = "respond hello";
  };
in
{
  name = "caddy";
  nodes = lan.nodes // {
    home.imports = [ lan.nodes.home site ];
    blank = site;
  };

  testScript = { nodes, ... }: ''
    HOME = "${nodes.home.networking.primaryIPAddress}"

    start_all()
    ${lan.ca}
    home.wait_for_unit("caddy.service")
    phone.wait_for_unit("multi-user.target")

    with subtest("a phone gets the site over https, with a certificate from the ACME server"):
        got = phone.wait_until_succeeds("curl -sS --cacert /tmp/ca.pem https://hello.example.org", timeout=60)
        assert got == "hello", got

    with subtest("only 80 and 443 answer"):
        for port in [80, 443]:
            phone.succeed(f"nc -z -w 2 {HOME} {port}")
        for port in [22, 2019]:
            phone.fail(f"nc -z -w 2 {HOME} {port}")

    with subtest("no other user on the server can give Caddy a new setup, and Caddy itself still can"):
        for door in ["http://localhost:2019/config/", "--unix-socket /run/caddy/admin.sock http://localhost/config/"]:
            home.fail(f"runuser -u nobody -- curl -sS --fail {door}")
        home.succeed("systemctl reload caddy.service")
        assert phone.succeed("curl -sS --cacert /tmp/ca.pem https://hello.example.org") == "hello"

    with subtest("with no values Caddy stays off"):
        blank.wait_for_unit("multi-user.target")
        blank.require_unit_state("caddy.service", "inactive")
  '';
}
