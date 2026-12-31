# Immich, the home's photos and videos, at immich.<domain>. Files are in /var/lib/immich, the rest in Postgres; Redis
# holds its queue. No machine learning, so no search by what's in a picture, and no faces.
{ config, lib, pkgs, ... }:
let
  cfg = (import ../cfg.nix).immich;
  image = import ./load-image.nix { inherit pkgs; image = cfg.image; };
  dir = "/var/lib/immich";
  env = "/run/otium-immich/env";
  uid = 2283;
  extensions = pkgs.writeShellScript "immich-extensions" ''
    ${pkgs.util-linux}/bin/runuser -u postgres -- ${config.services.postgresql.package}/bin/psql -q -v ON_ERROR_STOP=1 --single-transaction -d immich -f ${./immich.sql}
  '';
  prepare = pkgs.writeShellApplication {
    name = "immich-prepare";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      umask 077
      install -d -m 700 -o immich -g immich ${dir}/data
      printf '%s\n' "TZ=$TZ" > ${env}
    '';
  };
in
{
  imports = [ ./caddy.nix ./docker.nix ./values.nix ];

  # Reason: Postgres knows Immich by its user id. The image runs as root, which must not be what Postgres sees
  users.users.immich = { isSystemUser = true; group = "immich"; inherit uid; };
  users.groups.immich.gid = uid;
  services.postgresql = {
    enable = true;
    ensureDatabases = [ "immich" ];
    ensureUsers = [ { name = "immich"; ensureDBOwnership = true; } ];
    extensions = ps: [ ps.pgvector ps.vectorchord ];
    settings.shared_preload_libraries = [ "vchord.so" ];
  };
  # Reason: its own Redis, as its own user, so only Immich can open the socket
  services.redis.servers.immich = { enable = true; user = "immich"; group = "immich"; };

  virtualisation.oci-containers.containers.immich = {
    image = image.ref;
    pull = "never"; # it ships inside our image
    user = "${toString uid}:${toString uid}";
    ports = [ "127.0.0.1:${toString cfg.port}:2283" ];
    volumes = [ "${dir}/data:/data" "/run/postgresql:/run/postgresql" "/run/redis-immich:/run/redis-immich" ];
    environmentFiles = [ env ];
    environment = {
      # Reason: Postgres knows us by our user id on its socket, so there's no password to keep
      DB_HOSTNAME = "/run/postgresql";
      DB_USERNAME = "immich";
      DB_DATABASE_NAME = "immich";
      REDIS_SOCKET = "/run/redis-immich/redis.sock";
      IMMICH_CONFIG_MACHINE_LEARNING_ENABLED = "false";
      # Reason: the home's backup copies the database every hour, so Immich's own nightly copies would only fill the disk
      IMMICH_CONFIG_BACKUP_DATABASE_ENABLED = "false";
      # Reason: the home updates itself. A note that a new Immich is out asks the owner for something they can't do
      IMMICH_CONFIG_NEW_VERSION_CHECK_ENABLED = "false";
    };
  };
  systemd.services.docker-immich = {
    requires = [ "home-values.service" "postgresql.target" "redis-immich.service" ];
    after = [ "home-values.service" "postgresql.target" "redis-immich.service" ];
    serviceConfig = {
      EnvironmentFile = "/run/otium/home.env";
      RuntimeDirectory = "otium-immich";
      StateDirectory = "immich";
      # Reason: here and not at Postgres's start, so if they fail only Immich stays off, not every app
      ExecStartPre = [ image.load extensions (lib.getExe prepare) ];
    };
  };

  # Reason: until the home has made the owner's account, whoever comes first could make themselves Immich's admin.
  # immich-account.sh writes the file once the running Immich has its admin
  services.caddy.virtualHosts."immich.{$DOMAIN}".extraConfig = ''
    @made file {
      root /run
      try_files otium-immich-made
    }
    handle @made {
      reverse_proxy 127.0.0.1:${toString cfg.port}
    }
    handle {
      respond 503
    }
  '';
}
