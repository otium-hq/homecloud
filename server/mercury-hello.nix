# Mercury speaks first, once per home: as soon as the owner's chat account is signed in somewhere. The words are Mercury's
# own (BOOTSTRAP.md). What Mercury offers in the days after is planned first, so the owner doesn't wait while Mercury does it.
{ config, lib, pkgs, ... }:
let
  done = "/var/lib/otium/matrix/mercury.hello";
  intro = pkgs.callPackage ./intro.nix { words = config.otium.workspaces; inherit (config.otium) offers; };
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
        jq -c '.jobs[]' ${intro} | while read -r job; do
          # home.env brings the home's TZ
          at=$(date -Iseconds -d "$(jq -r '"\(.day - 1) days \(.time)"' <<< "$job")")
          # Reason: a job with the same declarationKey is changed, not added, when this starts over. Without an
          # owner Mercury could neither see nor drop it
          docker exec openclaw node dist/index.js gateway call cron.add --json --params "$(jq -c --arg at "$at" '{
            name, declarationKey: "otium:\(.name)", agentId: "assistant", sessionKey: "agent:assistant:main", sessionTarget: "current",
            owner: { agentId: "assistant", sessionKey: "agent:assistant:main" },
            wakeMode: "now", deleteAfterRun: true, schedule: { kind: "at", at: $at }, payload: { kind: "agentTurn", message },
            delivery: { mode: "announce" }
          }' <<< "$job")" < /dev/null
        done
        room="room:$(cat /var/lib/otium/matrix/mercury.room)"
        said=
        # Reason: the chat says whether it's done, not the command: it can fail after the message went out. An owner who
        # wrote first has started the conversation too
        while messages=$(otium-matrix-account messages mercury) || exit 1; [[ $messages == 0 ]]; do
          said=$(docker exec openclaw node dist/index.js agent --agent assistant --deliver --reply-channel matrix --reply-account mercury \
            --reply-to "$room" \
            --message "The owner just signed in to this chat for the first time. Start your first conversation with them.") || sleep 60
          echo "$said"
        done
        # Reason: model-router can put this in place of an answer, and that's no hello. These words need no model, and Mercury
        # starts the conversation when the owner answers
        if [[ $said == *"[I stopped here"* ]]; then
          until docker exec openclaw node dist/index.js message send --channel matrix --account mercury --target "$room" \
            --message "Hello, I'm Mercury, your assistant. Write me a few words, and we'll get started."; do sleep 60; done
        fi
        touch ${done}
      '';
    };
  };
}
