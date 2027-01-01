# While the owner has no phone, the keys of what's written to them wait for the home's own device (matrix-account.sh). These put
# them into the backup, where the next phone finds them with the home's password.
{ pkgs, ... }:
let
  request = "/var/lib/signup/new-phone"; # signup/store.py
  keys = first: {
    requires = [ "home-values.service" ];
    after = [ "home-values.service" "docker-synapse.service" ];
    path = [ (pkgs.callPackage ./matrix-account.nix { }) pkgs.curl pkgs.jq ];
    script = ''
      login=$(jq -r .owner_login /var/lib/otium/home.json)
      ${first}
      curl -sS --fail -o /dev/null --max-time 10 --retry 60 --retry-delay 2 --retry-max-time 120 --retry-all-errors \
        http://127.0.0.1:${toString (import ../cfg.nix).synapse.port}/health
      otium-matrix-account keys "$login"
    '';
    serviceConfig = { Type = "oneshot"; EnvironmentFile = "/run/otium/home.env"; TimeoutStartSec = "4m"; };
  };
in
{
  systemd.paths.owner-keys = { wantedBy = [ "multi-user.target" ]; pathConfig.PathExists = request; };
  systemd.services.owner-keys = keys ''
    rm -f ${request} # first, so a phone that's done in the meantime starts this again
  '' // { description = "Get the owner's waiting chat keys ready for their new phone"; };

  # Reason: a restore or an undone update throws that device away (put-back.sh). A new one isn't signed for a moment, and Element X
  # holds back what the owner writes meanwhile. A chat server that's broken must not keep the front door closed
  systemd.services.owner-keys-first = keys ''
    [[ -s /var/lib/otium/matrix/$login && ! -e /var/lib/otium-chat/$login ]] || exit 0
  '' // {
    description = "Make the home's device for the owner before the front door opens";
    wantedBy = [ "multi-user.target" ];
    before = [ "caddy.service" ];
  };
}
