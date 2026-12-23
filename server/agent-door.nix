# What the agents may ask the server: a socket in OpenClaw's container, and the plugin that makes it a tool for Vulcan
# (agent id engineer).
{ config, lib, pkgs, ... }:
let
  door = pkgs.writeShellApplication {
    name = "agent-door";
    runtimeInputs = [ config.systemd.package pkgs.coreutils pkgs.findutils pkgs.gnused ];
    text = "PATH=$PATH:/run/current-system/sw/bin\n" + builtins.readFile ./agent-door.sh; # otium-backup
  };
in
{
  imports = [ ./backup.nix ./openclaw.nix ];

  systemd.sockets.agent-door = {
    wantedBy = [ "sockets.target" ];
    socketConfig = {
      ListenStream = "/run/agent-door/backup";
      SocketMode = "0600";
      # Reason: the container's user is uid 1000, which has no name here, and SocketUser only takes a user it can look up
      ExecStartPost = "${pkgs.coreutils}/bin/chown 1000 /run/agent-door/backup";
      Accept = true;
      MaxConnections = 4;
    };
  };
  systemd.services."agent-door@".serviceConfig = { ExecStart = lib.getExe door; StandardInput = "socket"; StandardOutput = "socket"; RuntimeMaxSec = 60; };

  # Wants, not requires: the agents work without it
  systemd.services.docker-openclaw = { wants = [ "agent-door.socket" ]; after = [ "agent-door.socket" ]; };
  virtualisation.oci-containers.containers.openclaw.volumes = [ "/run/agent-door:/run/agent-door:ro" "${./backup-plugin}:/plugins/otium-backup:ro" ];
  otium.openclaw.plugins = [ "/plugins/otium-backup" ];
}
