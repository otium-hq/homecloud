# Signs the old phone out of every service: a new password for each, before a new phone gets any. Sign-up asks for it
# with a file (signup/store.py), because it runs as root and sign-up doesn't. `otium-phone` does the same over SSH.
{ pkgs, ... }:
let
  request = "/var/lib/signup/sign-out";
  phone = pkgs.writeShellApplication {
    name = "otium-phone";
    runtimeInputs = [ pkgs.gnused pkgs.python3 pkgs.util-linux ];
    text = ''
      # otium-phone new-code    print a code that sets up a new phone and signs the old one out, valid 10 minutes, and
      #                         the commands that give it to a phone on a cable
      # otium-phone sign-out    sign a lost phone out now, before there's a new one
      umask 007
      out=$(runuser -u signup -- python3 ${../signup}/store.py "''${1:-}" /var/lib/signup/signup.db)
      if [[ $1 == new-code ]]; then
        echo "$out"
        echo "adb shell 'content call --uri content://run.otium.setup.owner --method configure" \
          "--extra domain:s:$(sed -n s/^DOMAIN=//p /run/otium/home.env) --extra enrolToken:s:$out'"
        echo "adb shell am start -a run.otium.setup.PROVISION -n run.otium.setup/.MainActivity"
        exit
      fi
      last=
      while [[ -e ${request} ]]; do
        failed=$(cat ${request} 2>/dev/null || true)
        [[ -n $failed && $failed != "$last" ]] && echo "Still signed in to $failed; trying again."
        last=$failed
        sleep 1
      done
      echo "Signed out of everything."
    '';
  };
in
{
  imports = [ ./owner-accounts.nix ./signup.nix ];

  environment.systemPackages = [ phone ];

  # Reason: a file outlives a power cut, so the sign-out carries on at the next boot
  systemd.paths.sign-out = { wantedBy = [ "multi-user.target" ]; pathConfig.PathExists = request; };
  systemd.services.sign-out = {
    description = "Sign the old phone out of every service";
    requires = [ "home-values.service" ];
    after = [ "home-values.service" "docker-ntfy.service" "owner-accounts.service" "signup.service" ];
    path = map (file: pkgs.callPackage file { }) [ ./matrix-account.nix ./paperless-account.nix ./radicale-account.nix ] ++ [ pkgs.jq ];
    startLimitIntervalSec = 0; # never give up
    serviceConfig = { Type = "oneshot"; EnvironmentFile = "/run/otium/home.env"; Restart = "on-failure"; RestartSec = 10; };
    script = ''
      login=$(jq -r .owner_login /var/lib/otium/home.json)
      changed=/var/lib/otium/sign-out # a file per service that's done, so a retry skips it
      failed=
      mkdir -p $changed

      sign_out() { # service, the command that changes its password
        local service=$1
        shift
        [[ -e $changed/$service ]] && return
        if "$@"; then touch "$changed/$service"; else failed+="''${failed:+, }$service"; fi
      }
      # Its start makes a new password when there's none, and drops the old phone's open connection
      new_ntfy_password() { rm -f /var/lib/otium/ntfy-phone-password && systemctl restart docker-ntfy.service; }

      # Reason: one broken app must not leave the lost phone in the others
      sign_out notifications new_ntfy_password
      sign_out chat otium-matrix-account new-password "$login"
      sign_out documents otium-paperless-account new-password "$login"
      sign_out calendar otium-radicale-account new-password "$login"

      if [[ -n $failed ]]; then
        # Reason: made where only root can write; in sign-up's folder this name could be a link to somewhere else
        printf %s "$failed" > $changed.failed
        chown signup:signup $changed.failed
        chmod 660 $changed.failed # the power button's page writes it too
        mv -T $changed.failed ${request}
        exit 1
      fi
      systemctl restart signup.service # it reads the new passwords at start
      # Reason: the request goes last, because sign-up hands out nothing while it's there
      rm -r $changed
      rm ${request}
    '';
  };
}
