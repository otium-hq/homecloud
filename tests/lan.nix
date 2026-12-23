# A home's network for a service's test: a local ACME server, the home with its values, and a phone that trusts
# that server's certificates. sites are the <service> names; ca is the script that hands the phone the root.
{ pkgs, sites }:
let
  hosts = nodes: { ${nodes.home.networking.primaryIPAddress} = [ "example.org" ] ++ map (site: "${site}.example.org") sites; };
in
{
  nodes = {
    acme = { nodes, ... }: {
      imports = [ "${pkgs.path}/nixos/tests/common/acme/server" ];
      networking.hosts = hosts nodes;
    };
    home = { nodes, ... }: {
      systemd.tmpfiles.rules = [ "C /boot/otium-home.json 0600 - - - ${pkgs.callPackage ./home.nix { }}" ];
      services.caddy.acmeCA = "https://${nodes.acme.test-support.acme.caDomain}/dir";
      security.pki.certificateFiles = [ nodes.acme.test-support.acme.caCert ];
    };
    phone = { nodes, ... }: { networking.hosts = hosts nodes; };
  };
  ca = ''
    phone.wait_until_succeeds("curl -sk https://acme.test:15000/roots/0 > /tmp/ca.pem && grep -q BEGIN /tmp/ca.pem")
  '';
}
