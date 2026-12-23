# OpenClaw's gateway, the agents' runtime, at openclaw.<domain>. Its state is /var/lib/openclaw/state; the gateway
# token is made on first boot and kept in /var/lib/openclaw/token.
{ config, lib, pkgs, ... }:
let
  cfg = (import ../cfg.nix).openclaw;
  modelFile = config.otium.openclaw.modelFile;
  dir = "/var/lib/openclaw";
  secret = id: { source = "file"; provider = "home"; inherit id; };
  gatewayConfig = pkgs.writeText "openclaw.json" (builtins.toJSON {
    # Reason: every command an agent runs inherits the gateway's environment, so no secret goes in it
    secrets.providers.home = { source = "file"; path = "~/.openclaw/secrets.json"; mode = "json"; };
    gateway = {
      mode = "local";
      bind = "lan"; # inside the container; docker publishes it on the home's loopback only
      port = cfg.port;
      auth = { mode = "token"; token = secret "/gateway"; };
      trustedProxies = [ "172.17.0.1" ]; # Caddy, as the container sees it: docker's side of the bridge
    };
  });
  # Fills in one model from the owner's settings file
  addModel = pkgs.writeText "add-model.jq" ''
    ($model[0] | if (.base_url and .model and .api_key) then . else error("needs base_url, model and api_key") end) as $m
    | .models.providers.online = {
        baseUrl: $m.base_url, api: "openai-completions", apiKey: ${builtins.toJSON (secret "/model")},
        models: [{ id: $m.model, name: $m.model }]
      }
    | .agents.defaults.model.primary = "online/" + $m.model
  '';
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
    '' + lib.optionalString (modelFile != null) ''
      jq --slurpfile model ${modelFile} -f ${addModel} ${dir}/openclaw.json > ${dir}/with-model.json
      mv ${dir}/with-model.json ${dir}/openclaw.json
      jq --slurpfile model ${modelFile} '.model = $model[0].api_key' ${dir}/secrets.json > ${dir}/with-key.json
      mv ${dir}/with-key.json ${dir}/secrets.json
    '' + ''
      install -m 600 -o 1000 -g 1000 ${dir}/openclaw.json ${dir}/secrets.json ${dir}/state/
    '';
  };
in
{
  imports = [ ./caddy.nix ./docker.nix ./values.nix ];

  options.otium.openclaw.modelFile = lib.mkOption {
    type = lib.types.nullOr lib.types.str;
    default = null;
    example = "/var/lib/otium/model.json";
    description = "A root-only JSON file on the home with the hosted model's base_url (OpenAI style), model and api_key.";
  };

  config.virtualisation.oci-containers.containers.openclaw = {
    image = "${cfg.image.imageName}:${cfg.image.finalImageTag}";
    # Reason: the image ships inside ours, so first boot needs no registry
    imageFile = pkgs.dockerTools.pullImage cfg.image;
    ports = [ "127.0.0.1:${toString cfg.port}:${toString cfg.port}" ];
    volumes = [ "${dir}/state:/home/node/.openclaw" ];
    environment = {
      OPENCLAW_DISABLE_BONJOUR = "1";
      OPENCLAW_NO_AUTO_UPDATE = "1"; # updates come with our releases
      CLAWHUB_DISABLE_TELEMETRY = "1";
    };
    capabilities = { NET_RAW = false; NET_ADMIN = false; };
    extraOptions = [ "--security-opt=no-new-privileges:true" ];
  };
  config.systemd.services.docker-openclaw = {
    requires = [ "home-values.service" ];
    after = [ "home-values.service" ];
    serviceConfig = {
      EnvironmentFile = "/run/otium/home.env";
      StateDirectory = "openclaw";
      StateDirectoryMode = "0700";
      ExecStartPre = [ "${prepare}/bin/openclaw-prepare" ];
    };
  };

  config.services.caddy.virtualHosts."openclaw.{$DOMAIN}".extraConfig = "reverse_proxy 127.0.0.1:${toString cfg.port}";
}
