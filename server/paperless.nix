# Paperless, the home's documents, at paperless.<domain>. Files are in /var/lib/paperless, the rest in Postgres; Redis
# holds its queue.
{ lib, pkgs, ... }:
let
  cfg = (import ../cfg.nix).paperless;
  image = import ./load-image.nix { inherit pkgs; image = cfg.image; };
  dir = "/var/lib/paperless";
  env = "/run/otium-paperless/env";
  prepare = pkgs.writeShellApplication {
    name = "paperless-prepare";
    runtimeInputs = [ pkgs.coreutils pkgs.openssl ];
    text = ''
      umask 077
      if [[ ! -s ${dir}/secret-key ]]; then
        openssl rand -hex 32 > ${dir}/secret-key.tmp
        sync ${dir}/secret-key.tmp
        mv ${dir}/secret-key.tmp ${dir}/secret-key
      fi
      for folder in data media consume export; do install -d -m 700 -o paperless -g paperless ${dir}/$folder; done
      printf '%s\n' "PAPERLESS_URL=https://paperless.$DOMAIN" "PAPERLESS_TIME_ZONE=$TIME_ZONE" \
        "PAPERLESS_SECRET_KEY=$(cat ${dir}/secret-key)" \
        "USERMAP_UID=$(id -u paperless)" "USERMAP_GID=$(id -g paperless)" > ${env}
    '';
  };
in
{
  imports = [ ./caddy.nix ./docker.nix ./values.nix ];

  users.users.paperless = { isSystemUser = true; group = "paperless"; };
  users.groups.paperless = { };
  services.postgresql = {
    enable = true;
    ensureDatabases = [ "paperless" ];
    ensureUsers = [ { name = "paperless"; ensureDBOwnership = true; } ];
  };
  # Reason: its own Redis, as its own user, so only Paperless can open the socket
  services.redis.servers.paperless = { enable = true; user = "paperless"; group = "paperless"; };

  virtualisation.oci-containers.containers.paperless = {
    image = image.ref;
    pull = "never"; # it ships inside our image
    ports = [ "127.0.0.1:${toString cfg.port}:8000" ];
    volumes = map (folder: "${dir}/${folder}:/usr/src/paperless/${folder}") [ "data" "media" "consume" "export" ]
      ++ [ "/run/postgresql:/run/postgresql" "/run/redis-paperless:/run/redis-paperless" ];
    environmentFiles = [ env ];
    environment = {
      # Reason: Postgres knows us by our user id on its socket, so there's no password to keep
      PAPERLESS_DBENGINE = "postgresql";
      PAPERLESS_DBHOST = "/run/postgresql";
      PAPERLESS_REDIS = "unix:///run/redis-paperless/redis.sock";
    };
  };
  systemd.services.docker-paperless = {
    requires = [ "home-values.service" "postgresql.target" "redis-paperless.service" ];
    after = [ "home-values.service" "postgresql.target" "redis-paperless.service" ];
    serviceConfig = {
      EnvironmentFile = "/run/otium/home.env";
      RuntimeDirectory = "otium-paperless";
      StateDirectory = "paperless";
      # Reason: the container's user must pass through to its own folders
      StateDirectoryMode = "0711";
      ExecStartPre = [ image.load (lib.getExe prepare) ];
    };
  };

  services.caddy.virtualHosts."paperless.{$DOMAIN}".extraConfig = "reverse_proxy 127.0.0.1:${toString cfg.port}";
}
