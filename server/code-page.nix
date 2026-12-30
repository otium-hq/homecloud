# A short press of the power button shows a code for a new phone at http://otium.local:<port>, for 10 minutes and only
# to the home's own network (signup/code_page.py). Holding the button still cuts the power; the firmware does that.
{ config, lib, pkgs, ... }:
let
  cfg = (import ../cfg.nix).signup;
  lan = config.otium.lanInterface;
  python = pkgs.python3.withPackages (p: [ p.fastapi p.segno p.uvicorn ]);
in
{
  imports = [ ./signup.nix ];

  options.otium.lanInterface = lib.mkOption {
    type = lib.types.nullOr lib.types.str;
    default = null;
    example = "en+";
    description = "The interface on the home's own network; a trailing + matches any ending. Without it there's no code page, and the power button keeps its usual job.";
  };

  config = lib.mkIf (lan != null) {
    services.logind.settings.Login.HandlePowerKey = "ignore";
    services.acpid = {
      enable = true;
      # Reason: one press can arrive as two events; starting a unit that already runs does nothing
      powerEventCommands = "systemctl start --no-block code-page.service";
    };

    # Its own user: sign-up answers the internet, and must not reach what this page may ask for (backup-door.nix). It shares
    # sign-up's folder, for the codes and the sign-out, and must not trust what's in there
    users.users.code-page = { isSystemUser = true; group = "code-page"; extraGroups = [ "signup" ]; };
    users.groups.code-page = { };

    systemd.services.code-page = {
      after = [ "signup.service" ]; # it makes the folder; a server with no home yet has neither, and shows the restore page
      serviceConfig = {
        ExecStart = "${python}/bin/python ${../signup}/code_page.py /var/lib/signup/signup.db \${DOMAIN} ${toString cfg.codePort}";
        EnvironmentFile = "-/run/otium/home.env";
        RuntimeMaxSec = 600; # as long as the code works (signup/store.py)
        User = "code-page";
        UMask = "0007";
        # Reason: the home's own network and nobody else. The server's containers (172.17.0.0/16) stay out too, or an agent
        # could read the code and sign the owner out. So do its own programs, whatever address they use: lo carries them all,
        # and a broken-in sign-up could otherwise ask for the recovery sheet
        IPAddressDeny = "any";
        IPAddressAllow = [ "10.0.0.0/8" "192.168.0.0/16" ];
        RestrictNetworkInterfaces = "~lo";
        ReadWritePaths = [ "-/var/lib/signup" ];
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        PrivateDevices = true;
        NoNewPrivileges = true;
        CapabilityBoundingSet = "";
        RestrictAddressFamilies = [ "AF_INET" "AF_UNIX" ];
        MemoryMax = "256M";
      };
    };
    # Reason: only this interface, so a tunnel or a container can't reach the port whatever address it comes from
    networking.firewall.interfaces.${lan} = { allowedTCPPorts = [ cfg.codePort ]; allowedUDPPorts = [ 5353 ]; }; # and mDNS

    # otium.local, whatever the server's own hostname is
    services.avahi = {
      enable = true;
      openFirewall = false;
      settings = {
        server = { host-name = "otium"; use-ipv6 = false; };
        publish = { disable-publishing = false; publish-addresses = true; };
      };
    };
  };
}
