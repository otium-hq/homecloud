# For the home in a test: the provider of mailbox.nix has a name and a certificate that count, like a real one.
{ nodes, ... }:
{
  networking.nameservers = [ nodes.phone.networking.primaryIPAddress ]; # the lookup starts there
  networking.hosts.${nodes.phone.networking.primaryIPAddress} = [ "autoconfig.example.net" "imap.example.net" ];
  security.pki.certificateFiles = [ nodes.phone.environment.etc."provider.pem".source ];
  virtualisation.oci-containers.containers.mail-mcp = {
    volumes = [ "/etc/hosts:/etc/hosts:ro" "/etc/ssl/certs/ca-certificates.crt:/ca.pem:ro" ];
    environment.SSL_CERT_FILE = "/ca.pem";
  };
}
