# otium-check-home, the values file's check (check-home.sh), with the tools, time zones and reserved names it needs.
# users is a home's config.users.users.
{ users, lib, writeShellApplication, coreutils, jq, openssh, tzdata }:
let
  # Names the owner can't have: the agents' (both what they're called and their ids), and the server's own
  reserved = [ "mercury" "janus" "minerva" "atlas" "vulcan" "assistant" "frontdesk" "mind" "body" "engineer" ]
    ++ [ "admin" "root" "owner" "otium" "phone" ] # phone is ntfy's
    # Reason: not normal users, those are people, and the tower's owner may well have one
    ++ map (user: user.name) (lib.filter (user: !user.isNormalUser) (lib.attrValues users));
in
writeShellApplication {
  name = "otium-check-home";
  runtimeInputs = [ coreutils jq openssh ];
  text = ''
    ZONEINFO=${tzdata}/share/zoneinfo
    RESERVED=${lib.escapeShellArg (builtins.toJSON reserved)}
  '' + builtins.readFile ./check-home.sh;
}
