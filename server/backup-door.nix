# How the backup page asks for a backup, at the power button (code-page.nix) and at openclaw.<domain>/backup (owner-pages.nix):
# a socket only those two can open. Each request starts backup-door.sh as root, and nothing runs in between.
{ config, lib, pkgs, ... }:
let
  door = pkgs.writeShellApplication {
    name = "backup-door";
    runtimeInputs = [ pkgs.coreutils ];
    text = "PATH=$PATH:/run/current-system/sw/bin\n" + builtins.readFile ./spanish.sh + builtins.readFile ./backup-door.sh; # otium-backup
  };
in
{
  imports = [ ./backup.nix ./code-page.nix ./owner-pages.nix ];

  users.groups.backup-door.members = lib.optional (config.otium.lanInterface != null) "code-page";
  systemd.services.owner-pages.serviceConfig.SupplementaryGroups = [ "backup-door" ];
  systemd.sockets.backup-door = {
    wantedBy = [ "sockets.target" ];
    socketConfig = { ListenStream = "/run/backup-door/page"; SocketGroup = "backup-door"; SocketMode = "0660"; Accept = true; MaxConnections = 4; };
  };
  systemd.services."backup-door@" = {
    environment.RESTIC_CACHE_DIR = "/var/cache/restic-backups-home";
    serviceConfig = { ExecStart = lib.getExe door; StandardInput = "socket"; StandardOutput = "socket"; RuntimeMaxSec = 300; };
  };
}
