# The owner's own pages at openclaw.<domain>, behind the home's password: /take-control opens Mercury's browser
# (signup/browser_page.py), /mail connects a mailbox (signup/mail_page.py, mail-mcp.nix), /backup sets up the backup
# (signup/backup_page.py, backup-door.nix). They answer the internet, and docker
# is as good as root, so the browser's page only gets a door: a socket that takes no input and answers with the tab to show
# and a token that works once.
{ lib, pkgs, ... }:
let
  cfg = (import ../cfg.nix).openclaw;
  python = pkgs.python3.withPackages (p: [ p.fastapi p.segno p.uvicorn ]);
  door = pkgs.writeShellApplication {
    name = "browser-door";
    runtimeInputs = [ pkgs.coreutils pkgs.curl pkgs.docker ];
    # Reason: a command while OpenClaw starts can take its database, and then it can't start. The page asks again every 10 seconds.
    # Not /readyz, which also says no while the chat is broken, and then the browser would never open
    text = "curl -sf -m 5 -o /dev/null http://127.0.0.1:${toString cfg.port}/startupz && timeout 60 docker exec -i openclaw node --input-type=module - < ${./browser-door.mjs}";
  };
in
{
  imports = [ ./caddy.nix ./openclaw.nix ./owner-accounts.nix ./values.nix ];

  systemd.services.owner-pages = {
    description = "The owner's own pages at openclaw.<domain>";
    wantedBy = [ "multi-user.target" ];
    requires = [ "home-values.service" ];
    after = [ "home-values.service" "owner-accounts.service" ]; # those make the password
    path = [ (pkgs.callPackage ./pim-discovery.nix { }) ];
    # Reason: while a lost phone is being signed out the old password still stands, and its cookie with it
    unitConfig.ConditionPathExists = "!/var/lib/signup/sign-out";
    serviceConfig = {
      ExecStart = "${python}/bin/python ${../signup}/owner_pages.py \${CREDENTIALS_DIRECTORY}/password \${DOMAIN} ${toString cfg.pagePort}";
      EnvironmentFile = "/run/otium/home.env";
      LoadCredential = "password:/var/lib/otium/password";
      DynamicUser = true;
      SupplementaryGroups = [ "browser-door" ];
      Restart = "on-failure";
      RestartSec = 5;
      ProtectHome = true;
      PrivateDevices = true;
      CapabilityBoundingSet = "";
      RestrictAddressFamilies = [ "AF_INET" "AF_INET6" "AF_UNIX" ];
      MemoryMax = "256M";
    };
  };

  users.groups.browser-door = { };
  systemd.sockets.browser-door = {
    wantedBy = [ "sockets.target" ];
    socketConfig = { ListenStream = "/run/browser-door/page"; SocketGroup = "browser-door"; SocketMode = "0660"; Accept = true; MaxConnections = 4; };
  };
  systemd.services."browser-door@".serviceConfig = { ExecStart = lib.getExe door; StandardInput = "socket"; StandardOutput = "socket"; StandardError = "journal"; RuntimeMaxSec = 65; };

  services.caddy.virtualHosts."openclaw.{$DOMAIN}".extraConfig = ''
    @owner path /take-control* /backup /backup/* /mail /mail/*
    handle @owner {
      request_body {
        max_size 4KB
      }
      reverse_proxy 127.0.0.1:${toString cfg.pagePort}
    }
  '';
}
