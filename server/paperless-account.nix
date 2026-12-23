# The command that makes a person's Paperless account and gives it a new password (paperless-account.sh).
{ writeShellApplication, coreutils, docker, openssl }:
writeShellApplication {
  name = "otium-paperless-account";
  runtimeInputs = [ coreutils docker openssl ];
  text = builtins.readFile ./paperless-account.sh;
}
