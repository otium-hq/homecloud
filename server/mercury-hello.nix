# Mercury speaks first, once per home: as soon as the owner's chat account is signed in somewhere, the home sends the greeting,
# in the owner's language and without the model, so it's there at once. Then it plans what Mercury offers in the days after.
{ config, lib, pkgs, ... }:
let
  openclaw = "http://127.0.0.1:${toString (import ../cfg.nix).openclaw.port}";
  done = "/var/lib/otium/matrix/mercury.hello";
  folder = "/var/lib/openclaw/state/workspace-assistant";
  folders = map (id: "/var/lib/openclaw/state/workspace-${id}") (lib.attrNames config.otium.openclaw.settings.agents.entries);
  words = config.otium.workspaces;
  intro = pkgs.callPackage ./intro.nix { inherit words; inherit (config.otium) offers; };
in
{
  config = lib.mkIf (config.otium.model != null) {
    systemd.services.mercury-hello = {
      wantedBy = [ "multi-user.target" ];
      wants = [ "agent-accounts.service" ];
      after = [ "agent-accounts.service" "encrypted-chats.service" "docker-openclaw.service" ];
      unitConfig.ConditionPathExists = "!${done}";
      path = [ (pkgs.callPackage ./matrix-account.nix { }) config.virtualisation.docker.package pkgs.curl pkgs.jq ];
      serviceConfig = { EnvironmentFile = "/run/otium/home.env"; Restart = "on-failure"; RestartSec = 60; };
      script = builtins.readFile ./first-words.sh + ''
        owner=$(jq -r .owner_login /var/lib/otium/home.json)
        name=$(jq -r .owner_name /var/lib/otium/home.json)
        # Reason: each answer gets its own line, so when Synapse gives none the script stops and starts over
        while devices=$(otium-matrix-account devices "$owner") || exit 1; [[ $devices == 0 ]]; do sleep 5; done
        for each in ${toString folders}; do until [[ -e $each ]]; do sleep 5; done; done # OpenClaw's first start makes them
        # Reason: those folders are older than the first phone, and only that phone brings the language
        language=en
        if [[ $(cat /var/lib/signup/language 2> /dev/null) == es ]]; then
          language=es
          for each in ${toString folders}; do
            [[ -e $each/USER.md ]] || install -o 1000 -g 1000 -m 644 /dev/stdin "$each/USER.md" <<< $'# USER.md\n'
            grep -q "^- Language:" "$each/USER.md" || echo "- Language: Spanish" >> "$each/USER.md"
          done
        fi
        # Reason: the chat says whether it's done. An owner who wrote first has started the conversation, and then Mercury
        # says the greeting itself
        messages=$(otium-matrix-account messages mercury)
        if [[ $messages == 0 ]]; then
          hello=$(first_words ${words} $language "$name" hello)
          words=$(first_words ${words} $language "$name" said)
          install -o 1000 -g 1000 -m 644 /dev/stdin ${folder}/BOOTSTRAP.md <<< "$words"
          # Reason: not through OpenClaw. If its command is the first to need Mercury's chat connection, OpenClaw refuses
          # Mercury's tools in every chat until it restarts
          printf %s "$hello" | otium-matrix-account say mercury
        fi
        # Reason: a command while OpenClaw starts can take its database, and then it can't start
        until curl -sf -m 10 -o /dev/null ${openclaw}/readyz; do sleep 5; done
        room=$(cat /var/lib/otium/matrix/mercury.room)
        jq -c '.jobs[]' ${intro} | while read -r job; do
          # home.env brings the home's TZ
          at=$(date -Iseconds -d "$(jq -r '"\(.day - 1) days \(.time)"' <<< "$job")")
          # Reason: a job with the same declarationKey is changed, not added, when this starts over. Without an
          # owner Mercury could neither see nor drop it. OpenClaw sends a reminder where the owner last wrote, and before
          # their first words that's nowhere. It needs the room: what it sends to a person never counts as delivered
          docker exec openclaw node dist/index.js gateway call cron.add --json --params "$(jq -c --arg at "$at" --arg room "$room" '{
            name, declarationKey: "otium:\(.name)", agentId: "assistant", sessionKey: "agent:assistant:main", sessionTarget: "current",
            owner: { agentId: "assistant", sessionKey: "agent:assistant:main" },
            wakeMode: "now", deleteAfterRun: true, schedule: { kind: "at", at: $at }, payload: { kind: "agentTurn", message },
            delivery: { mode: "announce", channel: "matrix", accountId: "mercury", to: "room:\($room)" }
          }' <<< "$job")" < /dev/null
        done
        touch ${done}
      '';
    };
  };
}
