# otium-check-home, the values file's check (check-home.sh), with the tools and time zones it needs.
{ writeShellApplication, coreutils, jq, openssh, tzdata }:
writeShellApplication {
  name = "otium-check-home";
  runtimeInputs = [ coreutils jq openssh ];
  text = ''
    ZONEINFO=${tzdata}/share/zoneinfo
  '' + builtins.readFile ./check-home.sh;
}
