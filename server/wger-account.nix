# The command that makes a person's wger account and sets its password (wger-account.sh).
{ writeShellApplication, coreutils, docker, gawk, tzdata }:
writeShellApplication {
  name = "otium-wger-account";
  runtimeInputs = [ coreutils docker gawk ];
  runtimeEnv.ZONES = "${tzdata}/share/zoneinfo/zone.tab"; # which country a time zone is in
  text = builtins.readFile ./wger-account.sh;
}
