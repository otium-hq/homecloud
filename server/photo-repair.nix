# Every night, what Immich's queue lost goes back in (photo-repair.sh).
{ pkgs, ... }:
let
  repair = pkgs.writeShellApplication {
    name = "otium-photo-repair";
    runtimeInputs = [ pkgs.coreutils pkgs.curl pkgs.jq ];
    text = "PORT=${toString (import ../cfg.nix).immich.port}\n" + builtins.readFile ./photo-repair.sh;
  };
in
{
  systemd.services.photo-repair = {
    description = "Give Immich again what its queue lost";
    after = [ "docker-immich.service" ];
    serviceConfig = { Type = "oneshot"; ExecStart = "${repair}/bin/otium-photo-repair"; };
    startAt = "*-*-* 01:30:00";
  };
}
