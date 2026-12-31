# The home server sets up its router: every few minutes it looks at its gateway, and signs in only when that says it's one of
# our images (images.nix). A fresh or reset router gets the home's key, Wi-Fi and forwards; a claimed one only has its forwards checked.
{ config, lib, pkgs, ... }:
let
  claim = pkgs.writeShellApplication {
    name = "otium-claim-router";
    runtimeInputs = [ pkgs.curl pkgs.gawk pkgs.iproute2 pkgs.jq pkgs.openssh pkgs.openssl ];
    text = builtins.readFile ./claim.sh;
  };
in
{
  options.otium.router.enable = lib.mkEnableOption "setting up the home's OTIUM router. Off, the server never contacts its gateway for this";

  config = lib.mkIf config.otium.router.enable {
    assertions = [ { assertion = config.otium.lanInterface != null; message = "otium.router needs otium.lanInterface"; } ];

    systemd.services.claim-router = {
      description = "Set up the home's router";
      # Reason: after, not requires. This runs every few minutes, and would keep starting home-values on a server that has no
      # home yet, also halfway through a restore. claim.sh waits for the values instead
      after = [ "home-values.service" "network.target" ];
      environment = {
        LAN = config.otium.lanInterface;
        ZONES = "${pkgs.tzdata}/share/zoneinfo/zone.tab";
        SETTINGS = ./settings.sh;
      };
      serviceConfig = {
        Type = "oneshot";
        ExecStart = lib.getExe claim;
        RuntimeDirectory = "otium-router";
        UMask = "0077";
        TimeoutStartSec = 120;
      };
    };
    # Reason: a timer, so a home without a router, or one that's still starting, never holds up the server's own start
    systemd.timers.claim-router = {
      wantedBy = [ "timers.target" ];
      timerConfig = { OnBootSec = 20; OnUnitInactiveSec = 120; AccuracySec = "5s"; };
    };
  };
}
