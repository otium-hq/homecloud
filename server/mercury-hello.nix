# Mercury speaks first, once per home: as soon as the owner's chat account is signed in somewhere. The words are Mercury's
# own (BOOTSTRAP.md).
{ config, lib, pkgs, ... }:
let
  done = "/var/lib/otium/matrix/mercury.hello";
in
{
  config = lib.mkIf (config.otium.model != null) {
    systemd.services.mercury-hello = {
      wantedBy = [ "multi-user.target" ];
      wants = [ "agent-accounts.service" ];
      after = [ "agent-accounts.service" "docker-openclaw.service" ];
      unitConfig.ConditionPathExists = "!${done}";
      path = [ (pkgs.callPackage ./matrix-account.nix { }) config.virtualisation.docker.package pkgs.jq ];
      serviceConfig = { EnvironmentFile = "/run/otium/home.env"; Restart = "on-failure"; RestartSec = 60; };
      script = ''
        owner=$(jq -r .owner_login /var/lib/otium/home.json)
        # Reason: each answer gets its own line, so when Synapse gives none the script stops and starts over
        while devices=$(otium-matrix-account devices "$owner") || exit 1; [[ $devices == 0 ]]; do sleep 60; done
        # Reason: the chat says whether it's done, not the command: it can fail after the message went out. An owner who
        # wrote first has started the conversation too
        while messages=$(otium-matrix-account messages mercury) || exit 1; [[ $messages == 0 ]]; do
          docker exec openclaw node dist/index.js agent --agent assistant --deliver --reply-channel matrix --reply-account mercury \
            --reply-to "room:$(cat /var/lib/otium/matrix/mercury.room)" \
            --message "The owner just signed in to this chat for the first time. Start your first conversation with them." || sleep 60
        done
        touch ${done}
      '';
    };
  };
}
