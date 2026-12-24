# OpenClaw's gateway, the agents' runtime, at openclaw.<domain>. Its state is /var/lib/openclaw/state; the gateway
# token is made on first boot and kept in /var/lib/openclaw/token.
{ config, lib, pkgs, ... }:
let
  cfg = (import ../cfg.nix).openclaw;
  model = config.otium.openclaw.model;
  image = import ./load-image.nix { inherit pkgs; image = cfg.image; };
  dir = "/var/lib/openclaw";
  gatewayConfig = pkgs.writeText "openclaw.json" (builtins.toJSON ({
    # Reason: every command an agent runs inherits the gateway's environment, so no secret goes in it
    secrets.providers.home = { source = "file"; path = "~/.openclaw/secrets.json"; mode = "json"; };
    gateway = {
      mode = "local";
      bind = "lan"; # inside the container; docker publishes it on the home's loopback only
      port = cfg.port;
      auth = { mode = "token"; token = { source = "file"; provider = "home"; id = "/gateway"; }; };
      trustedProxies = [ "172.17.0.1" ]; # Caddy, as the container sees it: docker's side of the bridge
    };
    plugins.load.paths = config.otium.openclaw.plugins;
  } // lib.optionalAttrs (model != null) {
    models.providers.home = {
      baseUrl = model.baseUrl;
      api = "openai-completions";
      apiKey = "none"; # model-router holds the provider's key; OpenClaw just won't start a model without one
      models = [ ({
        id = model.name;
        name = model.name;
        compat.sendSessionAffinityHeaders = true; # model-router tells chats apart by the session_id header
      } // lib.optionalAttrs (model.contextTokens != null) { inherit (model) contextTokens; }) ];
    };
    agents.defaults.model.primary = "home/${model.name}";
  }));
  prepare = pkgs.writeShellApplication {
    name = "openclaw-prepare";
    runtimeInputs = [ pkgs.coreutils pkgs.jq pkgs.openssl ];
    text = ''
      umask 077
      # Reason: the image runs as node, uid 1000
      install -d -m 700 -o 1000 -g 1000 ${dir}/state
      if [[ ! -s ${dir}/token ]]; then
        openssl rand -hex 32 > ${dir}/token.tmp
        sync ${dir}/token.tmp
        mv ${dir}/token.tmp ${dir}/token
      fi

      jq '.gateway.controlUi.allowedOrigins = ["https://openclaw." + env.DOMAIN]' ${gatewayConfig} > ${dir}/openclaw.json
      jq -R '{ gateway: . }' ${dir}/token > ${dir}/secrets.json
      install -m 600 -o 1000 -g 1000 ${dir}/openclaw.json ${dir}/secrets.json ${dir}/state/
    '';
  };
in
{
  imports = [ ./caddy.nix ./docker.nix ./values.nix ];

  # Reason: model-router redacts everything before a provider sees it, so it's the only model address OpenClaw gets
  options.otium.openclaw.model = lib.mkOption {
    type = lib.types.nullOr (lib.types.submodule {
      options = {
        baseUrl = lib.mkOption { type = lib.types.str; description = "model-router's OpenAI-style address."; };
        name = lib.mkOption { type = lib.types.str; description = "The model to ask model-router for."; };
        contextTokens = lib.mkOption {
          type = lib.types.nullOr lib.types.ints.positive;
          default = null;
          description = "The smallest context the model may get, so OpenClaw compacts long chats in time.";
        };
      };
    });
    default = null;
    description = "Where agents think. Without it the gateway runs with no model.";
  };

  options.otium.openclaw.plugins = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = [ ];
    description = "Folders in the container with a plugin of ours.";
  };

  config.virtualisation.oci-containers.containers.openclaw = {
    image = image.ref;
    pull = "never"; # it ships inside our image
    ports = [ "127.0.0.1:${toString cfg.port}:${toString cfg.port}" ];
    volumes = [ "${dir}/state:/home/node/.openclaw" ];
    environment = {
      OPENCLAW_DISABLE_BONJOUR = "1";
      OPENCLAW_NO_AUTO_UPDATE = "1"; # updates come with our releases
      CLAWHUB_DISABLE_TELEMETRY = "1";
    };
    capabilities = { NET_RAW = false; NET_ADMIN = false; };
    # Reason: TZ comes from home.env; without it "remind me at 8" would mean 8 in UTC
    extraOptions = [ "--security-opt=no-new-privileges:true" "--env=TZ" ];
  };
  config.systemd.services.docker-openclaw = {
    requires = [ "home-values.service" ];
    after = [ "home-values.service" ];
    serviceConfig = {
      EnvironmentFile = "/run/otium/home.env";
      StateDirectory = "openclaw";
      StateDirectoryMode = "0700";
      ExecStartPre = [ image.load "${prepare}/bin/openclaw-prepare" ];
    };
  };

  config.services.caddy.virtualHosts."openclaw.{$DOMAIN}".extraConfig = "reverse_proxy 127.0.0.1:${toString cfg.port}";
}
