# What OpenClaw needs around it so that its agents can chat encrypted, and still can after a power cut (agent-keys.sh).
# logins: the agents' chat accounts.
logins:
{ config, lib, pkgs, ... }:
let
  cfg = import ../cfg.nix;
  otium-chat = pkgs.callPackage ../chat/package.nix { };
  AGENTS = lib.concatStringsSep " " logins;
  gateway = config.virtualisation.oci-containers.containers.openclaw;
  setup = pkgs.writeShellScript "openclaw-setup" ''
    exec docker run --rm -i --name openclaw-setup ${lib.escapeShellArgs (
      lib.concatMap (volume: [ "-v" volume ]) gateway.volumes
      ++ lib.mapAttrsToList (name: value: "--env=${name}=${value}") gateway.environment
      ++ gateway.extraOptions
      ++ [ gateway.image "node" "dist/index.js" "matrix" "encryption" "setup" "--recovery-key-stdin" "--json" ]
    )} --account "$1"
  '';
  keys = pkgs.writeShellApplication {
    name = "agent-keys";
    runtimeInputs = [ config.virtualisation.docker.package pkgs.coreutils pkgs.curl pkgs.findutils pkgs.gnused pkgs.jq otium-chat ];
    runtimeEnv = {
      inherit AGENTS;
      OPENCLAW_SETUP = "${setup}";
      SYNAPSE = "http://127.0.0.1:${toString cfg.synapse.port}";
    };
    text = builtins.readFile ./agent-keys.sh;
  };
  back = pkgs.writeShellApplication {
    name = "agents-back";
    runtimeInputs = [ (pkgs.callPackage ./matrix-account.nix { }) otium-chat config.virtualisation.docker.package pkgs.coreutils pkgs.curl pkgs.jq ];
    runtimeEnv = { inherit AGENTS; OPENCLAW = "http://127.0.0.1:${toString cfg.openclaw.port}"; };
    text = builtins.readFile ./agents-back.sh;
  };
  unread = pkgs.writeShellApplication {
    name = "agents-unread";
    runtimeInputs = [ otium-chat ];
    runtimeEnv = { inherit AGENTS; };
    text = ''
      failed=0
      for login in $AGENTS; do otium-chat unread "$login" --keys "/var/lib/otium-chat/$login" || failed=1; done
      exit $failed
    '';
  };
in
{
  config = lib.mkIf (config.otium.model != null) {
    systemd.services.agents-back = {
      description = "The agents ask again for what they missed while they were cut off";
      wantedBy = [ "docker-openclaw.service" ]; # so again after each of its starts
      after = [ "docker-openclaw.service" ];
      partOf = [ "docker-openclaw.service" ]; # one that still waits would go on with the start before
      startLimitIntervalSec = 0;
      serviceConfig = { Type = "oneshot"; EnvironmentFile = "/run/otium/home.env"; ExecStart = lib.getExe back; Restart = "on-failure"; RestartSec = 60; };
    };

    # In the week after that a phone can come back that still writes for the devices from before
    systemd.timers.agents-unread = { wantedBy = [ "timers.target" ]; timerConfig.OnCalendar = "*:0/5"; };
    systemd.services.agents-unread = {
      description = "The agents ask again for what they can't read";
      after = [ "agents-back.service" ];
      unitConfig.ConditionPathExistsGlob = "/var/lib/otium-chat/*/unread-since";
      serviceConfig = { Type = "oneshot"; EnvironmentFile = "/run/otium/home.env"; ExecStart = lib.getExe unread; };
    };

    systemd.services.docker-openclaw = {
      serviceConfig.ExecStartPre = lib.mkAfter [ (lib.getExe keys) ];
      # Reason: Synapse or Docker can be slow after a power cut, and the agents must not give up
      serviceConfig.RestartSec = 30;
      startLimitIntervalSec = 0;
      # Only after OpenClaw has ended by itself, with everything saved. A command cut off halfway leaves its container
      postStop = lib.mkAfter ''
        docker rm -f openclaw-setup > /dev/null 2>&1 || true
        # Reason: it often ends with 143, whether everything was saved or not. So what it said last counts, newest first, and only
        # in the run that has just ended: an older "completed cleanly" says nothing about this one
        said=$(journalctl -q -o cat -n 2 -g 'received SIGTERM; shutting down|\[shutdown\] completed' "_SYSTEMD_INVOCATION_ID=$INVOCATION_ID" || true)
        if [[ -e $RUNTIME_DIRECTORY/agents-ready && ''${EXIT_CODE-} == exited && ''${EXIT_STATUS-} =~ ^(0|143)$
            && $said == *"completed cleanly"*"received SIGTERM"* ]]; then
          sync
          touch /var/lib/otium-chat/agents-stopped
          sync /var/lib/otium-chat
        fi
      '';
    };
  };
}
