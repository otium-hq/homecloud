# Atlas's way into wger: wger's own MCP server, with the owner's token. Only OpenClaw has the password for it, so no agent
# ever holds the token. tools is everything Atlas may do there (agents.nix).
{ lib, pkgs, ... }:
let
  cfg = (import ../cfg.nix).wgerMcp;
  wger = (import ../cfg.nix).wger;
  image = import ./load-image.nix { inherit pkgs; image = cfg.image; };
  words = pkgs.callPackage ./wger-client.nix { };
  env = "/run/otium-wger-mcp/env";
  password = "/var/lib/otium/wger/mcp";
  prepare = pkgs.writeShellApplication {
    name = "wger-mcp-prepare";
    runtimeInputs = [ pkgs.coreutils pkgs.jq pkgs.openssl ];
    text = ''
      umask 077
      mkdir -p /var/lib/otium/wger
      if [[ ! -s ${password} ]]; then
        openssl rand -hex 32 > ${password}.tmp
        sync ${password}.tmp
        mv ${password}.tmp ${password}
      fi
      token=$(cat "/var/lib/otium/wger/$(jq -r .owner_login /var/lib/otium/home.json).token") # owner-accounts makes it
      printf '%s\n' "MCP_STATIC_TOKEN=$(cat ${password})" "WGER_API_KEY=$token" > ${env}
    '';
  };
in
{
  imports = [ ./docker.nix ./openclaw.nix ./owner-accounts.nix ./values.nix ./wger.nix ];

  virtualisation.oci-containers.containers.wger-mcp = {
    image = image.ref;
    pull = "never"; # it ships inside our image
    ports = [ "172.17.0.1:${toString cfg.port}:8765" ];
    environmentFiles = [ env ];
    volumes = map (file: "${words}/${file}:/app/.venv/lib/python3.12/site-packages/wger_api_client/models/${file}:ro")
      [ "source_enum.py" "metric_type_enum.py" "dynamic_type_enum.py" ];
    extraOptions = [ "--no-healthcheck" ]; # nothing here reads it, and it would log a line every 30 seconds
    environment = { MCP_AUTH = "static_token"; WGER_BASE_URL = "http://172.17.0.1:${toString wger.port}"; };
  };
  virtualisation.oci-containers.containers.wger.ports = [ "172.17.0.1:${toString wger.port}:8000" ];
  # Reason: from one container to another's port on the host is traffic to the host itself, which the firewall drops
  networking.firewall.interfaces.docker0.allowedTCPPorts = [ cfg.port wger.port ];
  systemd.services.docker-wger-mcp = {
    requires = [ "home-values.service" ];
    after = [ "home-values.service" "owner-accounts.service" ];
    serviceConfig = { RuntimeDirectory = "otium-wger-mcp"; ExecStartPre = [ image.load (lib.getExe prepare) ]; RestartSec = 10; };
  };
  systemd.services.docker-openclaw = { wants = [ "docker-wger-mcp.service" ]; after = [ "docker-wger-mcp.service" ]; };

  otium.openclaw.secrets.wger = password;
  otium.openclaw.settings.mcp.servers.wger = {
    url = "http://172.17.0.1:${toString cfg.port}/mcp";
    transport = "streamable-http";
    headers.Authorization = "Bearer {SECRET:wger}";
    toolFilter.include = import ./wger-tools.nix;
  };
}
