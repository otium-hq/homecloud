# Every night, what Immich's queue lost goes back in (photo-repair.sh).
{ config, pkgs, ... }:
let
  repair = pkgs.writeShellApplication {
    name = "otium-photo-repair";
    runtimeInputs = [ pkgs.coreutils pkgs.curl pkgs.jq pkgs.util-linux config.services.postgresql.package ];
    # Reason: Immich's /data is this folder on the host
    text = "PORT=${toString (import ../cfg.nix).immich.port}\nIMMICH=/var/lib/immich\n" + builtins.readFile ./photo-repair.sh;
  };
in
{
  systemd.services.photo-repair = {
    description = "Give Immich again what its queue lost";
    after = [ "docker-immich.service" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${repair}/bin/otium-photo-repair";
      # Reason: it waits through Immich's restarts, so a sign-in that stops working halfway would have it wait forever,
      # and the timer never starts a service that's still starting. This way the next night begins anew
      TimeoutStartSec = "20h";
    };
    startAt = "*-*-* 01:30:00";
  };
}
