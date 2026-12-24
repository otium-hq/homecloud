# The owner's account in every app, under the login name they chose when they ordered. Runs at every boot and makes only
# what's missing.
{ pkgs, ... }:
let
  cfg = import ../cfg.nix;
  accounts = map (file: pkgs.callPackage file { }) [ ./matrix-account.nix ./paperless-account.nix ./radicale-account.nix ];
in
{
  imports = [ ./paperless.nix ./radicale.nix ./synapse.nix ./values.nix ];

  systemd.services.owner-accounts = {
    description = "Make the owner's account in every app";
    wantedBy = [ "multi-user.target" ];
    requires = [ "home-values.service" ];
    wants = [ "docker-paperless.service" "docker-radicale.service" "docker-synapse.service" ];
    after = [ "home-values.service" "docker-paperless.service" "docker-radicale.service" "docker-synapse.service" ];
    path = accounts ++ [ pkgs.curl pkgs.jq ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      EnvironmentFile = "/run/otium/home.env";
      RuntimeDirectory = "owner-accounts"; # a file per app that's done
      RuntimeDirectoryPreserve = "restart";
      Restart = "on-failure";
      RestartSec = 30;
      # Reason: sign-up reads what this makes only when it starts, and an app that was slow to answer comes late
      ExecStartPost = "-${pkgs.systemd}/bin/systemctl try-restart --no-block signup.service";
    };
    script = ''
      login=$(jq -r .owner_login /var/lib/otium/home.json)
      name=$(jq -r .owner_name /var/lib/otium/home.json)
      # Reason: a started container can take a minute to answer, and a broken one may never
      ready() { curl -sS --fail -o /dev/null --max-time 10 --retry 60 --retry-delay 2 --retry-max-time 120 --retry-all-errors "http://127.0.0.1:$1"; }

      # Reason: one broken app has us try again and again, and Synapse refuses more than a few sign-ins. Without this there'd
      # be none left for a message to the owner, or for signing out a lost phone
      once() { # app, what answers when it's up, the command
        [[ -e $RUNTIME_DIRECTORY/$1 ]] || { ready "$2" && timeout 120 "''${@:3}" && touch "$RUNTIME_DIRECTORY/$1"; }
      }

      # Reason: one broken app must not keep the owner out of the others
      failed=0
      once matrix ${toString cfg.synapse.port}/health otium-matrix-account create "$login" "$name" || failed=1
      once paperless ${toString cfg.paperless.port}/accounts/login/ otium-paperless-account create "$login" "$name" || failed=1
      once radicale ${toString cfg.radicale.port}/.web/ otium-radicale-account create "$login" || failed=1
      exit $failed
    '';
  };
}
