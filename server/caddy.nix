# Caddy: the only service on the public address, on 80 and 443. It gets a certificate for each <service>.<domain>
# by itself. Each service's file adds its site: services.caddy.virtualHosts."<service>.{$DOMAIN}".
{ ... }:
{
  services.caddy = {
    enable = true;
    openFirewall = true;
    # Reason: the image is generic, so Caddy learns the home's domain when it starts, not from Nix
    environmentFile = "/run/otium/home.env";
  };
  systemd.services.caddy = {
    requires = [ "home-values.service" ];
    after = [ "home-values.service" ];
  };
}
