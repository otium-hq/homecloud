# The command that makes the owner's Immich account (immich-account.sh).
{ writeShellApplication, coreutils, curl, jq, mkpasswd, postgresql, util-linux }:
writeShellApplication {
  name = "otium-immich-account";
  runtimeInputs = [ coreutils curl jq mkpasswd postgresql util-linux ];
  runtimeEnv = {
    IMMICH = "http://127.0.0.1:${toString (import ../cfg.nix).immich.port}/api";
    MADE = "/run/otium-immich-made";
  };
  text = builtins.readFile ./immich-account.sh;
}
