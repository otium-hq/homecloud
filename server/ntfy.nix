# ntfy: push for the phone (UnifiedPush) and Matrix's push gateway, at ntfy.<domain>.
{ pkgs, ... }:
let
  cfg = (import ../cfg.nix).ntfy;
  env = "/run/otium-ntfy/env";
in
{
  imports = [ ./caddy.nix ./docker.nix ./values.nix ];

  virtualisation.oci-containers.containers.ntfy = {
    image = "${cfg.image.imageName}:${cfg.image.finalImageTag}";
    # Reason: the image ships inside ours, so first boot needs no registry
    imageFile = pkgs.dockerTools.pullImage cfg.image;
    cmd = [ "serve" ];
    ports = [ "127.0.0.1:${toString cfg.port}:80" ];
    volumes = [ "/var/lib/ntfy:/var/lib/ntfy" ];
    environmentFiles = [ env ];
    environment = {
      # Reason: Caddy sits in front, so rate limits must key on the real client, not the proxy
      # (Caddy replaces any X-Forwarded-For a visitor sends)
      NTFY_BEHIND_PROXY = "true";
      # Reason: Synapse and the other containers push from one address, so a busy chat would use up its limit.
      # This is docker's own network, which no outside visitor can connect from
      NTFY_VISITOR_REQUEST_LIMIT_EXEMPT_HOSTS = "172.17.0.0/16";
      NTFY_CACHE_FILE = "/var/lib/ntfy/cache.db";
      NTFY_AUTH_FILE = "/var/lib/ntfy/auth.db";
      NTFY_AUTH_DEFAULT_ACCESS = "deny-all";
      # Reason: UnifiedPush topic names are unguessable: Synapse writes and the phone reads, neither logs in
      NTFY_AUTH_ACCESS = "*:up*:rw";
    };
  };
  systemd.services.docker-ntfy = {
    requires = [ "home-values.service" ];
    after = [ "home-values.service" ];
    serviceConfig = {
      EnvironmentFile = "/run/otium/home.env";
      RuntimeDirectory = "otium-ntfy";
      StateDirectory = "ntfy";
      ExecStartPre = [ (pkgs.writeShellScript "ntfy-env" ''echo "NTFY_BASE_URL=https://ntfy.$DOMAIN" > ${env}'') ];
    };
  };

  services.caddy.virtualHosts."ntfy.{$DOMAIN}".extraConfig = "reverse_proxy 127.0.0.1:${toString cfg.port}";
}
