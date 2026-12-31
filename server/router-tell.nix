# Tells the owner how an update of the router went (router-tell.sh).
{ lib, pkgs, ... }:
{
  systemd.services.router-tell = {
    description = "Tell the owner how the router's update went";
    unitConfig.ConditionPathExists = "/var/lib/otium/router-update.json";
    serviceConfig = {
      Type = "oneshot";
      EnvironmentFile = "/run/otium/home.env";
      ExecStart = lib.getExe (pkgs.writeShellApplication {
        name = "otium-router-tell";
        runtimeInputs = [ (pkgs.callPackage ./matrix-account.nix { }) pkgs.coreutils pkgs.gnugrep pkgs.jq ];
        text = builtins.readFile ./router-tell.sh;
      });
    };
  };
  # Reason: after every look at the router (../router/claim.nix), so also when this server was off as the update ended, and
  # again when chat didn't answer
  systemd.services.claim-router = { onSuccess = [ "router-tell.service" ]; onFailure = [ "router-tell.service" ]; };
}
