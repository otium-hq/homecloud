# The home's values: the order station leaves otium-home.json on the boot partition; first boot checks it and
# moves it to /var/lib/otium/home.json, root-only. A service that reads it sets requires and after on
# home-values.service, so it stays off while the file is missing or bad.
{ config, lib, pkgs, ... }:
let
  checkHome = pkgs.callPackage ./check-home.nix { users = config.users.users; };
in
{
  systemd.services.home-values = {
    description = "Check and store the home's values";
    wantedBy = [ "multi-user.target" ];
    unitConfig.RequiresMountsFor = "/boot /var/lib/otium";
    path = [ checkHome config.systemd.package pkgs.jq pkgs.util-linux ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      StateDirectory = "otium";
      StateDirectoryMode = "0700";
      RuntimeDirectory = "otium";
      UMask = "0077";
    };
    script = ''
      flashed=/boot/otium-home.json
      stored=/var/lib/otium/home.json
      issue=/run/issue.d/otium.issue

      if [[ -e $flashed || ! -e $stored ]]; then
        if ! problems=$(otium-check-home $flashed 2>&1); then
          echo "$problems" >&2
          # Reason: no screen and no network yet, so the error waits on the login screen for a plugged-in monitor
          mkdir -p -m 755 /run/issue.d
          printf '\nOTIUM setup problem in otium-home.json:\n%s\n\n' "$problems" > $issue
          chmod 644 $issue
          agetty --reload
          exit 1
        fi

        # Reason: each step is on disk before the next, so a power cut always leaves one whole copy
        install -m 600 $flashed $stored.tmp
        sync $stored.tmp
        mv $stored.tmp $stored
        sync /var/lib/otium
        rm $flashed
        sync /boot
      fi

      # What services may know of the home without reading its secrets
      jq -r '"DOMAIN=\(.domain)\nTZ=\(.time_zone)"' $stored > /run/otium/home.env
    '' + lib.optionalString (config.time.timeZone == null) ''
      # Reason: updates restart the home at night, and that has to be the owner's night. The check above lets no bad zone in,
      # but zones get renamed, and that must not keep every app off
      timedatectl set-timezone "$(jq -r .time_zone $stored)" || echo "time_zone: unknown here, so the clock stays on $(timedatectl show -P Timezone)" >&2
    '';
  };
}
