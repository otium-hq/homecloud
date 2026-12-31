# The command that makes a person's Matrix account and gives it a new password (matrix-account.sh).
{ writeShellApplication, callPackage, coreutils, curl, docker, jq, openssl }:
writeShellApplication {
  name = "otium-matrix-account";
  runtimeInputs = [ coreutils curl docker jq openssl (callPackage ../chat/package.nix { }) ];
  text = ''
    PORT=${toString (import ../cfg.nix).synapse.port}
  '' + builtins.readFile ./matrix-account.sh;
}
