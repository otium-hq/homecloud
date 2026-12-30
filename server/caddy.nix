# Caddy: the only service on the public address, on 80 and 443. It gets a certificate for each <service>.<domain>
# by itself. Each service's file adds its site: services.caddy.virtualHosts."<service>.{$DOMAIN}".
{ ... }:
{
  services.caddy = {
    enable = true;
    openFirewall = true;
    # Reason: the image is generic, so Caddy learns the home's domain when it starts, not from Nix
    environmentFile = "/run/otium/home.env";
    # Reason: by default any user on the server may give Caddy a new setup, and so send the home's visitors elsewhere.
    # Only Caddy's own user can open this one; a reload still goes through it
    globalConfig = "admin unix//run/caddy/admin.sock";
  };
  systemd.services.caddy = {
    requires = [ "home-values.service" ];
    after = [ "home-values.service" ];
    serviceConfig.RuntimeDirectory = "caddy"; # for the socket above
  };
}
