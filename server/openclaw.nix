# OpenClaw's gateway, the agents' runtime, at openclaw.<domain>. Its state is /var/lib/openclaw/state; the gateway
# token is made on first boot and kept in /var/lib/openclaw/gateway.env.
{ pkgs, ... }:
let
  cfg = (import ../cfg.nix).openclaw;
  dir = "/var/lib/openclaw";
  config = pkgs.writeText "openclaw.json" (builtins.toJSON {
    gateway = {
      mode = "local";
      bind = "lan"; # inside the container; docker publishes it on the home's loopback only
      port = cfg.port;
      auth.mode = "token";
      trustedProxies = [ "172.17.0.1" ]; # Caddy, as the container sees it: docker's side of the bridge
    };
  });
  prepare = pkgs.writeShellApplication {
    name = "openclaw-prepare";
    runtimeInputs = [ pkgs.coreutils pkgs.jq pkgs.openssl ];
    text = ''
      umask 077
      # Reason: the image runs as node, uid 1000
      install -d -m 700 -o 1000 -g 1000 ${dir}/state
      if [[ ! -s ${dir}/gateway.env ]]; then
        echo "OPENCLAW_GATEWAY_TOKEN=$(openssl rand -hex 32)" > ${dir}/gateway.env.tmp
        sync ${dir}/gateway.env.tmp
        mv ${dir}/gateway.env.tmp ${dir}/gateway.env
      fi
      jq '.gateway.controlUi.allowedOrigins = ["https://openclaw." + env.DOMAIN]' ${config} > ${dir}/openclaw.json
      install -m 600 -o 1000 -g 1000 ${dir}/openclaw.json ${dir}/state/openclaw.json
    '';
  };
in
{
  imports = [ ./caddy.nix ./docker.nix ./values.nix ];

  virtualisation.oci-containers.containers.openclaw = {
    image = "${cfg.image.imageName}:${cfg.image.finalImageTag}";
    # Reason: the image ships inside ours, so first boot needs no registry
    imageFile = pkgs.dockerTools.pullImage cfg.image;
    ports = [ "127.0.0.1:${toString cfg.port}:${toString cfg.port}" ];
    volumes = [ "${dir}/state:/home/node/.openclaw" ];
    environmentFiles = [ "${dir}/gateway.env" ];
    environment = {
      OPENCLAW_DISABLE_BONJOUR = "1";
      OPENCLAW_NO_AUTO_UPDATE = "1"; # updates come with our releases
      CLAWHUB_DISABLE_TELEMETRY = "1";
    };
    capabilities = { NET_RAW = false; NET_ADMIN = false; };
    extraOptions = [ "--security-opt=no-new-privileges:true" ];
  };
  systemd.services.docker-openclaw = {
    requires = [ "home-values.service" ];
    after = [ "home-values.service" ];
    serviceConfig = {
      EnvironmentFile = "/run/otium/home.env";
      StateDirectory = "openclaw";
      StateDirectoryMode = "0700";
      ExecStartPre = [ "${prepare}/bin/openclaw-prepare" ];
    };
  };

  services.caddy.virtualHosts."openclaw.{$DOMAIN}".extraConfig = "reverse_proxy 127.0.0.1:${toString cfg.port}";
}
