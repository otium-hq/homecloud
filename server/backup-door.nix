# How the power button's page asks for a backup: a socket only its user can open. Each request starts backup-door.sh as
# root, and nothing runs in between.
{ config, lib, pkgs, ... }:
let
  door = pkgs.writeShellApplication {
    name = "backup-door";
    runtimeInputs = [ config.systemd.package pkgs.coreutils ];
    text = "PATH=$PATH:/run/current-system/sw/bin\n" + builtins.readFile ./spanish.sh + builtins.readFile ./backup-door.sh; # otium-backup
  };
in
{
  imports = [ ./backup.nix ./code-page.nix ];

  config = lib.mkIf (config.otium.lanInterface != null) {
    systemd.sockets.backup-door = {
      wantedBy = [ "sockets.target" ];
      socketConfig = { ListenStream = "/run/backup-door/page"; SocketGroup = "code-page"; SocketMode = "0660"; Accept = true; MaxConnections = 4; };
    };
    systemd.services."backup-door@" = {
      environment.RESTIC_CACHE_DIR = "/var/cache/restic-backups-home";
      serviceConfig = { ExecStart = lib.getExe door; StandardInput = "socket"; StandardOutput = "socket"; RuntimeMaxSec = 300; };
    };
  };
}
