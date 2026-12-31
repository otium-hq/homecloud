# wger's sync service (PowerSync), at wger.<domain>/ps. wger's phone app reads through it, and that's why it also works
# without a connection. Everything it stores is made from wger's database, so it's in no backup: it makes it again by itself.
#
# It keeps its place in Postgres's log, and with that in it no release without wal_level=logical (postgres.nix) can start
# Postgres any more. The updater can go back to one, so this waits until a new release is there to stay. Whoever switches a
# home by hand, like the live one: first a release with that setting, and one with this after the first has started twice.
{ config, lib, pkgs, ... }:
let
  apps = import ../cfg.nix;
  cfg = apps.wgerSync;
  image = import ./load-image.nix { inherit pkgs; image = cfg.image; };
  wger = "http://127.0.0.1:${toString apps.wger.port}/api/v2";
  env = "/run/otium-wger-sync/env";
  # wger's own settings for it, and the list of what goes to which phone. They have to fit wger's version
  files = pkgs.fetchFromGitHub { owner = "wger-project"; repo = "docker"; inherit (cfg.files) tag hash; };
  settings = assert lib.assertMsg (lib.hasPrefix "${cfg.files.tag}-" apps.wger.image.finalImageTag) "wgerSync.files are for another version of wger";
    pkgs.runCommand "wger-sync-settings" { } ''
      mkdir $out
      cd ${files}/services/config-powersync
      # Reason: what's new in a table only reaches the phones once the service reads wger's tables again, and it does that
      # when this file changes
      { echo "# wger ${apps.wger.image.finalImageTag}"; cat sync_rules.yaml; } > $out/sync_rules.yaml
      # Reason: nobody reads its metrics, and they'd take a port on the server
      grep -v prometheus_port powersync.yaml > $out/powersync.yaml
    '';
  prepare = pkgs.writeShellApplication {
    name = "wger-sync-prepare";
    runtimeInputs = [ config.services.postgresql.package pkgs.coreutils pkgs.curl pkgs.openssl pkgs.util-linux ];
    text = ''
      umask 077
      password=$(openssl rand -hex 32)
      runuser -u postgres -- psql -q -v ON_ERROR_STOP=1 <<< "ALTER ROLE wger_sync PASSWORD '$password'; GRANT pg_read_all_data TO wger_sync"
      printf '%s\n' "PS_DATABASE_URI=postgres://wger_sync:$password@127.0.0.1/wger" \
        "PS_STORAGE_PG_URI=postgres://wger_sync:$password@127.0.0.1/wger_sync" > ${env}
      # Reason: a new wger changes its tables when it starts, and answers after that. On a new home this takes minutes
      curl -sS --fail -o /dev/null --retry 300 --retry-delay 3 --retry-all-errors ${wger}/version/ 2> /dev/null
    '';
  };
in
{
  imports = [ ./wger.nix ];

  services.postgresql = {
    ensureDatabases = [ "wger_sync" ];
    ensureUsers = [ { name = "wger_sync"; ensureDBOwnership = true; ensureClauses.replication = true; } ];
    # Reason: it can't use Postgres's socket, and it has no business in the other apps' databases
    authentication = ''
      host wger,wger_sync wger_sync 127.0.0.1/32 scram-sha-256
      host all            wger_sync all          reject
    '';
  };

  virtualisation.oci-containers.containers.wger-sync = {
    image = image.ref;
    pull = "never"; # it ships inside our image
    cmd = [ "start" "-r" "unified" ];
    volumes = [ "${settings}:/config:ro" ];
    environmentFiles = [ env ];
    environment = {
      POWERSYNC_CONFIG_PATH = "/config/powersync.yaml";
      PS_JWKS_URL = "${wger}/powersync-keys";
      PS_PORT = toString cfg.port;
    };
    networks = [ "host" ]; # Reason: Postgres listens on the server's loopback only. The firewall keeps the port shut
  };
  systemd.services.docker-wger-sync = {
    unitConfig.ConditionPathExists = "!/var/lib/otium-update/trying"; # see the top; update.sh starts it after that
    requires = [ "postgresql.target" ];
    wants = [ "docker-wger.service" ];
    after = [ "postgresql.target" "docker-wger.service" ];
    serviceConfig = {
      RuntimeDirectory = "otium-wger-sync";
      ExecStartPre = [ image.load (lib.getExe prepare) ];
      RestartSec = 10;
    };
  };

  services.caddy.virtualHosts."wger.{$DOMAIN}".extraConfig = ''
    handle_path /ps/* {
      reverse_proxy 127.0.0.1:${toString cfg.port}
    }
  '';
}
