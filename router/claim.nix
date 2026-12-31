# The home server sets up its router: every few minutes it looks at its gateway, and signs in only when that says it's one of
# our images (images.nix). A fresh or reset router gets the home's key, Wi-Fi and forwards; a claimed one only has its forwards checked.
{ config, lib, pkgs, ... }:
let
  cfg = config.otium.router;
  script = name: file: pkgs.writeShellApplication {
    inherit name;
    runtimeInputs = [ pkgs.curl pkgs.gawk pkgs.iproute2 pkgs.jq pkgs.openssh pkgs.openssl ];
    text = builtins.readFile ./gateway.sh + builtins.readFile file;
  };
in
{
  options.otium.router = {
    enable = lib.mkEnableOption "setting up the home's OTIUM router. Off, the server never contacts its gateway for this";
    images = lib.mkOption {
      type = lib.types.str;
      default = "${pkgs.writeText "router-images.json" "{}"}";
      description = "JSON file with every published image: {model: {build: path}}. Only models that can rescue themselves after a power cut, because they're updated at night, with nobody around.";
    };
    outside = lib.mkOption {
      type = lib.types.str;
      default = "https://acme-v02.api.letsencrypt.org/directory"; # the home already asks there for its certificates
      description = "A page on the internet, to see whether it works through the router.";
    };
    patience = lib.mkOption { type = lib.types.ints.positive; default = 600; description = "Seconds a router waits for our word on a new image, before it goes back to the old one."; };
  };

  config = lib.mkIf cfg.enable {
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
        IMAGES = cfg.images;
      };
      serviceConfig = {
        Type = "oneshot";
        ExecStart = lib.getExe (script "otium-claim-router" ./claim.sh);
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

    systemd.services.update-router = {
      description = "Put the newest image on the home's router";
      after = [ "home-values.service" "network.target" ];
      # Not while the server tries a new release of its own (server/update.nix), which is over by 5
      unitConfig.ConditionPathExists = "!/var/lib/otium-update/trying";
      startAt = "*-*-* 05:15:00";
      environment = { LAN = config.otium.lanInterface; IMAGES = cfg.images; PATIENCE = toString cfg.patience; OUTSIDE = cfg.outside; };
      serviceConfig = {
        Type = "oneshot";
        ExecStart = lib.getExe (script "otium-update-router" ./update.sh);
        RuntimeDirectory = "otium-update-router";
        UMask = "0077";
        TimeoutStartSec = cfg.patience + 600;
      };
    };
  };
}
