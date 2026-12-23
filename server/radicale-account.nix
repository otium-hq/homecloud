# The command that makes a person's calendar and contacts login and gives it a new password (radicale-account.sh).
{ writeShellApplication, coreutils, curl, gawk, gnugrep, mkpasswd, openssl }:
writeShellApplication {
  name = "otium-radicale-account";
  runtimeInputs = [ coreutils curl gawk gnugrep mkpasswd openssl ];
  text = ''
    PORT=${toString (import ../cfg.nix).radicale.port}
  '' + builtins.readFile ./radicale-account.sh;
}
