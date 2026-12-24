# `otium-update-choice`: which release this home takes next, if any.
{ writeShellApplication, coreutils, jq, openssh }:
writeShellApplication {
  name = "otium-update-choice";
  runtimeInputs = [ coreutils jq openssh ];
  text = builtins.readFile ./update-choice.sh;
}
