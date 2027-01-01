# The owner's chats with the home and its agents are encrypted. Only in a release that stays: a chat can't go back, and the release
# before may not be able to read it. So an update starts this at its end (update.sh), and every other start does too.
{ pkgs, ... }:
{
  systemd.services.encrypted-chats = {
    description = "Encrypt the owner's chats with the home and its agents";
    wantedBy = [ "owner-accounts.service" "agent-accounts.service" ]; # those make the chats, and may need more than one try
    after = [ "owner-accounts.service" "agent-accounts.service" ];
    unitConfig.ConditionPathExists = "!/var/lib/otium-update/trying";
    path = [ (pkgs.callPackage ./matrix-account.nix { }) ];
    serviceConfig = { Type = "oneshot"; EnvironmentFile = "/run/otium/home.env"; Restart = "on-failure"; RestartSec = 30; };
    script = ''
      shopt -s nullglob
      for room in /var/lib/otium/matrix/*.room; do otium-matrix-account encrypt "$(basename "$room" .room)"; done
    '';
  };
}
