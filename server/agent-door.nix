# What the agents may ask the server: a socket in OpenClaw's container, and the plugin that makes tools of it for Vulcan
# (agent id engineer).
{ config, lib, pkgs, ... }:
let
  door = pkgs.writeShellApplication {
    name = "agent-door";
    runtimeInputs = [ config.systemd.package pkgs.coreutils pkgs.findutils pkgs.gnugrep pkgs.gnused pkgs.jq ];
    # Where the owner sets a backup up. The agents know it from here only
    runtimeEnv.SETUP =
      if config.otium.lanInterface != null
      then "To set it up, the owner presses the power button on the server, opens http://otium.local:8788/backup within 10 minutes, and types the key of the storage service or picks the USB drive there."
      else "To set it up, you propose a storage service first. Then the owner runs this on the server, over SSH: sudo otium-backup accept. It asks for the key and shows the recovery sheet. This server takes no USB drive.";
    runtimeEnv.NO_UPDATES = # what a server without update.nix says
      if config.otium.lanInterface != null
      then "updates are not switched on for this home yet"
      else "updates of this server are tested first, then the people who look after it put them on, usually at night. They cannot be started from here";
    text = "PATH=$PATH:/run/current-system/sw/bin\n" + builtins.readFile ./agent-door.sh; # otium-backup
  };
in
{
  imports = [ ./backup.nix ./code-page.nix ./openclaw.nix ];

  systemd.sockets.agent-door = {
    wantedBy = [ "sockets.target" ];
    socketConfig = {
      ListenStream = "/run/agent-door/ask";
      SocketMode = "0600";
      # Reason: the container's user is uid 1000, which has no name here, and SocketUser only takes a user it can look up
      ExecStartPost = "${pkgs.coreutils}/bin/chown 1000 /run/agent-door/ask";
      Accept = true;
      MaxConnections = 4;
    };
  };
  systemd.services."agent-door@".serviceConfig = { ExecStart = lib.getExe door; StandardInput = "socket"; StandardOutput = "socket"; RuntimeMaxSec = 60; };

  # Wants, not requires: the agents work without it
  systemd.services.docker-openclaw = { wants = [ "agent-door.socket" ]; after = [ "agent-door.socket" ]; };
  virtualisation.oci-containers.containers.openclaw.volumes = [ "/run/agent-door:/run/agent-door:ro" "${./home-plugin}:/plugins/otium-home:ro" ];
  otium.openclaw.plugins = [ "/plugins/otium-home" ];
}
