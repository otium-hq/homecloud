# The command that makes the owner's account in the vault and gives it a new password (vaultwarden-account.sh).
{ fetchurl, runCommand, writeShellApplication, coreutils, nodejs-slim, postgresql, util-linux }:
let
  # Bitwarden's own code for keys and passwords, the same as in its apps
  bitwarden = runCommand "bitwarden-sdk" {
    src = fetchurl {
      url = "https://registry.npmjs.org/@bitwarden/sdk-internal/-/sdk-internal-0.2.0-main.1396.tgz";
      hash = "sha512-k1vcEn7cTCWWsC7qmhq9Hr3axGce2c5j8l+L1+/0mWaT+3lUQJrm9nlJJRDUcM1JOzq6D/CGNtRcFT1cX8A2TA==";
    };
  } "mkdir $out && tar xzf $src -C $out --strip-components=2 package/node";
in
writeShellApplication {
  name = "otium-vaultwarden-account";
  runtimeInputs = [ coreutils nodejs-slim postgresql util-linux ];
  runtimeEnv = {
    VAULT = "http://127.0.0.1:${toString (import ../cfg.nix).vaultwarden.port}";
    BITWARDEN = "${bitwarden}/bitwarden_wasm_internal.js";
    ACCOUNT = ./vaultwarden-account.mjs;
    OPEN = "/run/otium-vault-open";
  };
  text = builtins.readFile ./vaultwarden-account.sh;
}
