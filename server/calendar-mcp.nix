# Mercury's way into the owner's calendar: caldav-mcp, with the owner's own sign-in to Radicale. Only OpenClaw has the
# password for it, so no agent ever holds the calendar's.
# Its answers don't get the mark for other people's words: only the owner and Mercury write in there. The day
# invitations from others come in, they need it.
{ lib, pkgs, ... }:
let
  cfg = (import ../cfg.nix).calendarMcp;
  radicale = (import ../cfg.nix).radicale;
  image = import ./load-image.nix { inherit pkgs; image = cfg.image; };
  env = "/run/otium-calendar-mcp/env";
  password = "/var/lib/otium/radicale/mcp";
  prepare = pkgs.writeShellApplication {
    name = "calendar-mcp-prepare";
    runtimeInputs = [ pkgs.coreutils pkgs.jq pkgs.openssl ];
    text = ''
      umask 077
      mkdir -p /var/lib/otium/radicale
      if [[ ! -s ${password} ]]; then
        openssl rand -hex 32 > ${password}.tmp
        sync ${password}.tmp
        mv ${password}.tmp ${password}
      fi
      login=$(jq -r .owner_login /var/lib/otium/home.json)
      printf '%s\n' "MCP_AUTH_TOKEN=$(cat ${password})" "CALDAV_USERNAME=$login" "CALDAV_PASSWORD=$(cat "/var/lib/otium/radicale/$login")" > ${env}
    '';
  };
in
{
  imports = [ ./docker.nix ./openclaw.nix ./owner-accounts.nix ./radicale.nix ./values.nix ];

  virtualisation.oci-containers.containers.calendar-mcp = {
    image = image.ref;
    pull = "never"; # it ships inside our image
    ports = [ "172.17.0.1:${toString cfg.port}:3000" ];
    environmentFiles = [ env ];
    environment = {
      CALDAV_BASE_URL = "http://172.17.0.1:${toString radicale.port}";
      CALDAV_ALLOW_INSECURE_HTTP = "true"; # it never leaves the server
      MCP_ACCESS = "no-send"; # nobody else gets an invitation
    };
    # Reason: TZ comes from home.env, so an appointment that repeats keeps its hour when the clocks change
    extraOptions = [ "--no-healthcheck" "--env=TZ" ];
  };
  virtualisation.oci-containers.containers.radicale.ports = [ "172.17.0.1:${toString radicale.port}:5232" ];
  # Reason: from one container to another's port on the host is traffic to the host itself, which the firewall drops
  networking.firewall.interfaces.docker0.allowedTCPPorts = [ cfg.port radicale.port ];
  systemd.services.docker-calendar-mcp = {
    requires = [ "home-values.service" ];
    after = [ "home-values.service" "owner-accounts.service" ];
    serviceConfig = {
      EnvironmentFile = "/run/otium/home.env";
      RuntimeDirectory = "otium-calendar-mcp";
      ExecStartPre = [ image.load (lib.getExe prepare) ];
      RestartSec = 10; # it stops when it can't sign in, so it tries until the calendar is up
    };
  };
  systemd.services.docker-openclaw = { wants = [ "docker-calendar-mcp.service" ]; after = [ "docker-calendar-mcp.service" ]; };

  otium.openclaw.secrets.calendar = password;
  otium.openclaw.settings.mcp.servers.calendar = {
    url = "http://172.17.0.1:${toString cfg.port}/mcp";
    transport = "streamable-http";
    headers.Authorization = "Bearer {SECRET:calendar}";
    # Not its to-dos: a reminder is OpenClaw's own, which speaks up in chat
    toolFilter.include = [ "list_calendars" "list_events" "create_event" "update_event" "delete_event" ];
  };
}
