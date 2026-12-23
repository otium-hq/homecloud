# ntfy: push for the phone (UnifiedPush) and Matrix's push gateway, at ntfy.<domain>. The phone's password is made on
# first boot and kept in /var/lib/otium/ntfy-phone-password; sign-up hands it over.
{ pkgs, ... }:
let
  cfg = (import ../cfg.nix).ntfy;
  image = import ./load-image.nix { inherit pkgs; image = cfg.image; };
  env = "/run/otium-ntfy/env";
  prepare = pkgs.writeShellApplication {
    name = "ntfy-prepare";
    runtimeInputs = [ pkgs.coreutils pkgs.mkpasswd pkgs.openssl ];
    text = ''
      umask 077
      password=/var/lib/otium/ntfy-phone-password
      if [[ ! -s $password ]]; then
        openssl rand -hex 32 > $password.tmp
        sync $password.tmp
        mv $password.tmp $password
      fi
      # Reason: ntfy takes only bcrypt, and refuses a cost under 10
      hash=$(mkpasswd -m bcrypt -R 10 -s < $password)
      printf '%s\n' "NTFY_BASE_URL=https://ntfy.$DOMAIN" "NTFY_AUTH_USERS=phone:$hash:user" > ${env}
    '';
  };
in
{
  imports = [ ./caddy.nix ./docker.nix ./values.nix ];

  virtualisation.oci-containers.containers.ntfy = {
    image = image.ref;
    pull = "never"; # it ships inside our image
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
      # Anyone may push to a UnifiedPush topic, as Synapse does without a login; only the phone reads them
      NTFY_AUTH_ACCESS = "*:up*:wo,phone:up*:ro";
    };
  };
  systemd.services.docker-ntfy = {
    requires = [ "home-values.service" ];
    after = [ "home-values.service" ];
    serviceConfig = {
      EnvironmentFile = "/run/otium/home.env";
      RuntimeDirectory = "otium-ntfy";
      StateDirectory = "ntfy";
      ExecStartPre = [ image.load "${prepare}/bin/ntfy-prepare" ];
    };
  };

  services.caddy.virtualHosts."ntfy.{$DOMAIN}".extraConfig = "reverse_proxy 127.0.0.1:${toString cfg.port}";
}
