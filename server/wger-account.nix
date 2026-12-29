# The command that makes a person's wger account and sets its password (wger-account.sh).
{ writeShellApplication, coreutils, docker }:
writeShellApplication {
  name = "otium-wger-account";
  runtimeInputs = [ coreutils docker ];
  text = builtins.readFile ./wger-account.sh;
}
