# Mercury speaks first, once per home: as soon as the owner's chat account is signed in somewhere, the home sends the greeting,
# in the owner's language and without the model, so it's there at once. Then it plans what Mercury offers in the days after.
{ config, lib, pkgs, ... }:
let
  done = "/var/lib/otium/matrix/mercury.hello";
  folder = "/var/lib/openclaw/state/workspace-assistant";
  words = config.otium.workspaces;
  intro = pkgs.callPackage ./intro.nix { inherit words; inherit (config.otium) offers; };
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
      script = builtins.readFile ./first-words.sh + ''
        owner=$(jq -r .owner_login /var/lib/otium/home.json)
        name=$(jq -r .owner_name /var/lib/otium/home.json)
        # Reason: each answer gets its own line, so when Synapse gives none the script stops and starts over
        while devices=$(otium-matrix-account devices "$owner") || exit 1; [[ $devices == 0 ]]; do sleep 5; done
        # Reason: Mercury's folder is older than the first phone, and only that phone brings the language
        language=en
        if [[ $(cat /var/lib/signup/language 2> /dev/null) == es ]]; then language=es; fi
        first_conversation() { # say|said
          [[ -e ${folder}/BOOTSTRAP.md ]] || return 0 # Mercury deletes it when that conversation is over
          words=$(first_words ${words} $language "$name" "$1")
          install -o 1000 -g 1000 -m 644 /dev/stdin ${folder}/BOOTSTRAP.md <<< "$words"
        }
        hello=$(first_words ${words} $language "$name" hello)
        tried=
        # Reason: the chat says whether it's done, not the command: it can fail after the message went out. An owner who
        # wrote first has started the conversation too, and then Mercury says the greeting itself
        while messages=$(otium-matrix-account messages mercury) || exit 1; [[ $messages == 0 ]]; do
          if [[ ! $tried ]]; then
            first_conversation say
            if [[ $language == es ]] && ! grep -qx -- "- Language: Spanish" ${folder}/USER.md; then echo "- Language: Spanish" >> ${folder}/USER.md; fi
          fi
          tried=1
          docker exec openclaw node dist/index.js message send --channel matrix --account mercury \
            --target "room:$(cat /var/lib/otium/matrix/mercury.room)" --message "$hello" || sleep 5
        done
        if [[ $tried ]]; then first_conversation said; fi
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
        touch ${done}
      '';
    };
  };
}
