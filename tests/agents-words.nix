# The agents' words for tests/agents.nix. now: ours, plus an offer a home can keep and one it can't yet. next: a new release.
{ runCommand, jq, agents }:
rec {
  now = runCommand "words" { nativeBuildInputs = [ jq ]; } ''
    cp -r ${agents} $out
    chmod -R u+w $out
    echo "Esta es tu primera conversación con el propietario." > $out/bootstrap/assistant.es.md
    echo "Henryk Wisniewski is a name in our own words." >> $out/workspaces/assistant/AGENTS.md
    jq '.still_to_come |= sub("Still to come: [^.]*"; "Still to come: {jobs}")
      | .jobs += [{ name: "intro-tea", day: 3, time: "10:00", message: "offer tea" }, { name: "intro-x", day: 3, time: "11:00", message: "offer x" }]' \
      ${agents}/bootstrap/intro.json > $out/bootstrap/intro.json
  '';
  next = runCommand "new-words" { } ''
    cp -r ${now} $out
    chmod -R u+w $out
    echo "A rule from the new release." >> $out/workspaces/assistant/AGENTS.md
    echo "The interview of the new release." >> $out/bootstrap/assistant.md
    sed -i 's/^description: .*/description: A skill from the new release/' $out/workspaces/assistant/skills/backup/SKILL.md
  '';
}
