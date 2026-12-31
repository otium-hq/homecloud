# The owner's account in every app, under the login name they chose when they ordered. Runs at every boot and makes only
# what's missing. One password opens them all; it's in /var/lib/otium/password.
{ pkgs, ... }:
let
  cfg = import ../cfg.nix;
  accounts = map (file: pkgs.callPackage file { }) [ ./immich-account.nix ./matrix-account.nix ./paperless-account.nix ./radicale-account.nix ./wger-account.nix ];
in
{
  imports = [ ./immich.nix ./paperless.nix ./radicale.nix ./synapse.nix ./values.nix ./wger.nix ];

  systemd.services.owner-accounts = {
    description = "Make the owner's account in every app";
    wantedBy = [ "multi-user.target" ];
    requires = [ "home-values.service" ];
    wants = [ "docker-immich.service" "docker-paperless.service" "docker-radicale.service" "docker-synapse.service" "docker-wger.service" ];
    after = [ "home-values.service" "docker-immich.service" "docker-paperless.service" "docker-radicale.service" "docker-synapse.service" "docker-wger.service" ];
    path = accounts ++ [ pkgs.curl pkgs.diceware pkgs.jq ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      EnvironmentFile = "/run/otium/home.env";
      Restart = "on-failure";
      RestartSec = 30;
    };
    script = ''
      login=$(jq -r .owner_login /var/lib/otium/home.json)
      name=$(jq -r .owner_name /var/lib/otium/home.json)
      cd /var/lib/otium
      umask 077
      if [[ ! -s password ]]; then
        diceware -n 5 -d - --no-caps > password.tmp # a person types it on a laptop
        sync password.tmp
        mv password.tmp password
      fi
      # Each app's script takes the password it finds, and only makes one when there's none
      for app in matrix paperless radicale; do
        mkdir -p $app
        [[ -s $app/$login ]] || install -m 600 password "$app/$login"
      done
      sign_ins() { sha256sum password ./*/"$login"*; }
      before=$(sign_ins)

      # Reason: a started container can take a minute to answer, and a broken one may never
      ready() { curl -sS --fail -o /dev/null --max-time 10 --retry 60 --retry-delay 2 --retry-max-time 120 --retry-all-errors "http://127.0.0.1:$1"; }

      # Reason: one broken app must not keep the owner out of the others
      failed=0
      { ready ${toString cfg.synapse.port}/health && timeout 120 otium-matrix-account create "$login" "$name"; } || failed=1
      { ready ${toString cfg.paperless.port}/accounts/login/ && timeout 120 otium-paperless-account create "$login" "$name"; } || failed=1
      { ready ${toString cfg.radicale.port}/.web/ && timeout 120 otium-radicale-account create "$login"; } || failed=1
      { ready ${toString cfg.wger.port}/api/v2/version/ && timeout 120 otium-wger-account create "$login" "$name" < password; } || failed=1
      # Off while its photos are still coming back (restore-photos.sh, which starts this again)
      [[ -e /var/lib/otium-backup/photos-coming ]] ||
        { ready ${toString cfg.immich.port}/api/server/ping && timeout 120 otium-immich-account create "$login" "$name" < password; } || failed=1
      # Reason: sign-up reads these only when it starts, and an app that was slow to answer comes late
      [[ $(sign_ins) == "$before" ]] || systemctl try-restart --no-block signup.service || true
      exit $failed
    '';
  };
}
