# The command that makes the owner's Immich account (immich-account.sh).
{ writeShellApplication, coreutils, curl, jq }:
writeShellApplication {
  name = "otium-immich-account";
  runtimeInputs = [ coreutils curl jq ];
  runtimeEnv = {
    IMMICH = "http://127.0.0.1:${toString (import ../cfg.nix).immich.port}/api";
    MADE = "/run/otium-immich-made";
  };
  text = builtins.readFile ./immich-account.sh;
}
