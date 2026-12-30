# Synapse, the home's own Matrix server, at matrix.<domain>. It talks to no other server, nobody can register, and
# rooms can't be encrypted (otium ADR §5).
# Media and the signing key are in /var/lib/synapse; everything else is in Postgres.
{ lib, pkgs, ... }:
let
  cfg = (import ../cfg.nix).synapse;
  image = import ./load-image.nix { inherit pkgs; image = cfg.image; };
  dir = "/var/lib/synapse";
  run = "/run/otium-synapse";
  noKeys = builtins.toJSON { errcode = "M_FORBIDDEN"; error = "This home keeps no encryption keys."; };
  synapseConfig = pkgs.writeText "homeserver.json" (builtins.toJSON {
    report_stats = false;
    listeners = [ {
      port = 8008;
      type = "http";
      tls = false;
      x_forwarded = true;
      bind_addresses = [ "0.0.0.0" ]; # inside the container; docker publishes it on the home's loopback only
      resources = [ { names = [ "client" ]; } ];
    } ];
    # Reason: Postgres knows us by our user id on its socket, so there's no password to keep
    database = { name = "psycopg2"; args = { host = "/run/postgresql"; user = "synapse"; dbname = "synapse"; }; };
    media_store_path = "/data/media_store";
    signing_key_path = "/data/signing.key";
    registration_shared_secret_path = "/config/registration-secret";
    enable_registration = false;
    # An empty list blocks every other server
    federation_domain_whitelist = [ ];
    trusted_key_servers = [ ];
    modules = [ { module = "refuse_encryption.RefuseEncryption"; config = { }; } ];
    # The room where the server itself writes to the owner; they can't leave it, and never have to accept it
    server_notices = { system_mxid_localpart = "otium"; system_mxid_display_name = "Your home"; room_name = "Your home"; auto_join = true; };
    # Reason: a push carries ids, never the message's text, whatever the app asks for
    push.include_content = false;
    # Reason: pushes go to the home's own ntfy, on an address Synapse blocks by default
    ip_range_whitelist = [ "172.17.0.1" ];
  });
  prepare = pkgs.writeShellApplication {
    name = "synapse-prepare";
    runtimeInputs = [ pkgs.coreutils pkgs.jq pkgs.openssl pkgs.postgresql pkgs.util-linux ];
    text = ''
      umask 077
      if [[ ! -s ${dir}/registration-secret ]]; then
        openssl rand -hex 32 > ${dir}/registration-secret.tmp
        sync ${dir}/registration-secret.tmp
        mv ${dir}/registration-secret.tmp ${dir}/registration-secret
      fi
      jq '. + { server_name: env.DOMAIN, public_baseurl: "https://matrix.\(env.DOMAIN)/" }' ${synapseConfig} > ${run}/homeserver.yaml
      cp ${dir}/registration-secret ${run}/
      install -d -m 700 -o synapse -g synapse ${dir}/data
      # Reason: only these two; systemd takes back the whole folder if its owner changes
      chown synapse:synapse ${run}/homeserver.yaml ${run}/registration-secret
      # Reason: a home's public name may not loop back through its router, so ntfy is mapped straight to Caddy
      printf '%s\n' "127.0.0.1 localhost" "172.17.0.1 ntfy.$DOMAIN" > ${run}/hosts
      chmod 644 ${run}/hosts
      printf '%s\n' "UID=$(id -u synapse)" "GID=$(id -g synapse)" > ${run}/env

      # Reason: Synapse refuses a database that isn't UTF8 with C collation, which NixOS can't ask for per database
      cd /
      runuser -u postgres -- psql -tAc "SELECT 1 FROM pg_database WHERE datname = 'synapse'" | grep -q 1 \
        || runuser -u postgres -- createdb --owner=synapse --template=template0 --encoding=UTF8 --locale=C synapse
    '';
  };
in
{
  imports = [ ./caddy.nix ./docker.nix ./ntfy.nix ./values.nix ];

  users.users.synapse = { isSystemUser = true; group = "synapse"; };
  users.groups.synapse = { };
  services.postgresql = { enable = true; ensureUsers = [ { name = "synapse"; } ]; };

  virtualisation.oci-containers.containers.synapse = {
    image = image.ref;
    pull = "never"; # it ships inside our image
    ports = [ "127.0.0.1:${toString cfg.port}:8008" ];
    volumes = [
      "${dir}/data:/data"
      "${run}/homeserver.yaml:/config/homeserver.yaml:ro"
      "${run}/registration-secret:/config/registration-secret:ro"
      "${run}/hosts:/etc/hosts:ro"
      "/run/postgresql:/run/postgresql"
      "${./refuse_encryption.py}:/modules/refuse_encryption.py:ro"
    ];
    environment = { SYNAPSE_CONFIG_PATH = "/config/homeserver.yaml"; PYTHONPATH = "/modules"; };
    environmentFiles = [ "${run}/env" ];
  };
  systemd.services.docker-synapse = {
    requires = [ "home-values.service" "postgresql.target" ];
    after = [ "home-values.service" "postgresql.target" ];
    serviceConfig = {
      EnvironmentFile = "/run/otium/home.env";
      RuntimeDirectory = "otium-synapse";
      StateDirectory = "synapse";
      StateDirectoryMode = "0700";
      ExecStartPre = [ image.load "${lib.getExe prepare}" ];
    };
  };

  # Reason: only what apps use; the admin API stays off the public address
  services.caddy.virtualHosts."matrix.{$DOMAIN}".extraConfig = ''
    @client path /_matrix/client/* /_matrix/media/* /_synapse/client/*
    # Reason: once an account has identity keys, Element X won't let a second phone in without the first one. No chat here
    # is encrypted, so refuse to keep them; it carries on without
    @identity {
      method POST PUT
      path_regexp ^/_matrix/client/[^/]+/keys/device_signing/upload$
    }
    handle @identity {
      header Content-Type application/json
      respond `${noKeys}` 403
    }
    # Reason: once this is answered, Element X looks a single time whether the phone is verified, or asks its owner to
    # confirm their identity. It learns that from another request at the same moment, so this one gets its refusal late:
    # nothing listens on port 1, and Caddy tries for 3 seconds
    @backup {
      method POST PUT
      path_regexp ^/_matrix/client/[^/]+/room_keys/
    }
    handle @backup {
      reverse_proxy 127.0.0.1:1 {
        lb_try_duration 3s
        lb_try_interval 500ms
      }
    }
    handle_errors {
      @late {
        method POST PUT
        path_regexp ^/_matrix/client/[^/]+/room_keys/
      }
      handle @late {
        header Content-Type application/json
        respond `${noKeys}` 403
      }
    }
    # Reason: Element X makes an identity and registers the phone at the same moment. If the phone goes first, without the
    # identity's signature, the owner ends up at "Confirm your digital identity" with no way on. Refused, it tries again signed
    @unsigned {
      method POST
      path_regexp ^/_matrix/client/[^/]+/keys/upload$
      header_regexp User-Agent "^Element X"
      vars_regexp {http.request.body} `"device_keys"\s*:\s*\{`
      not vars_regexp {http.request.body} `"signatures"\s*:\s*\{\s*"@[^"]*"\s*:\s*\{\s*"[^"]*"\s*:\s*"[^"]*"\s*,`
    }
    handle @unsigned {
      header Content-Type application/json
      respond `{"errcode": "M_LIMIT_EXCEEDED", "error": "Sign this phone's keys first.", "retry_after_ms": 500}` 429
    }
    handle @client {
      reverse_proxy 127.0.0.1:${toString cfg.port}
    }
    handle {
      respond 404
    }
  '';
  # How apps find the server from an @name:<domain> address, and where Element learns not to offer encryption.
  # start-page.nix answers the rest of the bare domain
  services.caddy.virtualHosts."{$DOMAIN}".extraConfig = ''
    handle /.well-known/matrix/client {
      header Content-Type application/json
      header Access-Control-Allow-Origin *
      respond `{"m.homeserver": {"base_url": "https://matrix.{$DOMAIN}"}, "io.element.e2ee": {"default": false, "force_disable": true}}`
    }
  '';
}
