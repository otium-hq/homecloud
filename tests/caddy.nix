# Caddy learns the home's domain from its values, gets a certificate from a local ACME server and serves a site;
# with no values it stays off.
{ pkgs, ... }:
let
  site = {
    imports = [ ../server/caddy.nix ../server/values.nix ];
    services.caddy.virtualHosts."hello.{$DOMAIN}".extraConfig = "respond hello";
  };
in
{
  name = "caddy";

  nodes = {
    acme = { nodes, ... }: {
      imports = [ "${pkgs.path}/nixos/tests/common/acme/server" ];
      networking.hosts.${nodes.home.networking.primaryIPAddress} = [ "hello.example.org" ];
    };
    home = { nodes, ... }: {
      imports = [ site ];
      systemd.tmpfiles.rules = [ "C /boot/otium-home.json 0600 - - - ${pkgs.callPackage ./home.nix { }}" ];
      services.caddy.acmeCA = "https://${nodes.acme.test-support.acme.caDomain}/dir";
      security.pki.certificateFiles = [ nodes.acme.test-support.acme.caCert ];
    };
    blank = site;
    phone = { nodes, ... }: {
      networking.hosts.${nodes.home.networking.primaryIPAddress} = [ "hello.example.org" ];
    };
  };

  testScript = { nodes, ... }: ''
    HOME = "${nodes.home.networking.primaryIPAddress}"

    start_all()
    acme.wait_for_unit("pebble.service")
    home.wait_for_unit("caddy.service")
    phone.wait_for_unit("multi-user.target")

    with subtest("a phone gets the site over https, with a certificate from the ACME server"):
        phone.wait_until_succeeds("curl -sk https://acme.test:15000/roots/0 > /tmp/ca.pem && grep -q BEGIN /tmp/ca.pem")
        got = phone.wait_until_succeeds("curl -sS --cacert /tmp/ca.pem https://hello.example.org", timeout=60)
        assert got == "hello", got

    with subtest("only 80 and 443 answer"):
        for port in [80, 443]:
            phone.succeed(f"nc -z -w 2 {HOME} {port}")
        for port in [22, 2019]:
            phone.fail(f"nc -z -w 2 {HOME} {port}")

    with subtest("with no values Caddy stays off"):
        blank.wait_for_unit("multi-user.target")
        blank.require_unit_state("caddy.service", "inactive")
  '';
}
