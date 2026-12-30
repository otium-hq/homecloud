# Signs the old phone out of every service: a new password for each, before a new phone gets any. Sign-up asks for it
# with a file (signup/store.py), because it runs as root and sign-up doesn't. `otium-phone` does the same over SSH.
{ config, pkgs, ... }:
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
        # Reason: without clear-task, a setup that is already open only comes to the front
        echo "adb shell am start --activity-clear-task -a run.otium.setup.PROVISION -n run.otium.setup/.MainActivity"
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

  # Reason: the lost phone must be out of what works before it can reach the home again, also after an update or its undoing.
  # One attempt, because a broken app must not keep the front door closed
  systemd.services.sign-out-first = {
    description = "Sign a lost phone out before the front door opens";
    wantedBy = [ "multi-user.target" ];
    before = [ "caddy.service" ];
    after = [ "home-values.service" "update-check.service" ];
    unitConfig.ConditionPathExists = request;
    serviceConfig = { Type = "oneshot"; TimeoutStartSec = "15m"; ExecStart = "-${config.systemd.package}/bin/systemctl start sign-out.service"; };
  };

  # Reason: a file outlives a power cut, so the sign-out carries on at the next boot
  systemd.paths.sign-out = { wantedBy = [ "multi-user.target" ]; pathConfig.PathExists = request; };
  systemd.services.sign-out = {
    description = "Sign the old phone out of every service";
    requires = [ "home-values.service" ];
    after = [ "home-values.service" "docker-ntfy.service" "owner-accounts.service" "signup.service" "update-check.service" ];
    path = map (file: pkgs.callPackage file { }) [ ./matrix-account.nix ./paperless-account.nix ./radicale-account.nix ./wger-account.nix ] ++ [ pkgs.diceware pkgs.jq pkgs.util-linux ];
    startLimitIntervalSec = 0; # never give up
    serviceConfig = { Type = "oneshot"; EnvironmentFile = "/run/otium/home.env"; Restart = "on-failure"; RestartSec = 10; };
    script = ''
      # Reason: the updater holds this while it copies, so no copy has a sign-out that's halfway
      exec 9> /run/otium-sign-out.lock
      flock 9
      login=$(jq -r .owner_login /var/lib/otium/home.json)
      changed=/var/lib/otium/sign-out # a file per service that's done, so a retry skips it
      failed=
      mkdir -p $changed
      umask 077
      # Reason: kept from the first try to the last, so every app ends up with the same one
      if [[ ! -s $changed/password ]]; then
        # Reason: a sign-out that an older release began gave these their own passwords
        rm -f $changed/{chat,documents,calendar,health}
        diceware -n 5 -d - --no-caps > $changed.password
        sync $changed.password
        mv $changed.password $changed/password
      fi
      new_password() { # app
        install -m 600 $changed/password "/var/lib/otium/$1/$login.new"
        timeout 60 "otium-$1-account" new-password "$login"
      }

      sign_out() { # service, the command that changes its password
        local service=$1
        shift
        [[ -e $changed/$service ]] && return
        if "$@"; then touch "$changed/$service" && sync "$changed/$service"; else failed+="''${failed:+, }$service"; fi
      }
      # Every command gets a minute: an app that hangs must not keep the lost phone in the others, or hold up an update
      # Its start makes a new password when there's none, and drops the old phone's open connection
      new_ntfy_password() { rm -f /var/lib/otium/ntfy-phone-password && timeout 60 systemctl restart docker-ntfy.service; }

      new_health_password() {
        timeout 60 otium-wger-account new-password "$login" < $changed/password || return
        # Atlas's way into wger reads the new token when it starts. Reason for true: the phone is out, whatever this does
        systemctl try-restart --no-block docker-wger-mcp.service || true
      }

      # Reason: one broken app must not leave the lost phone in the others
      sign_out notifications new_ntfy_password
      sign_out chat new_password matrix
      sign_out documents new_password paperless
      sign_out calendar new_password radicale
      sign_out health new_health_password

      if [[ -n $failed ]]; then
        # Reason: made where only root can write; in sign-up's folder this name could be a link to somewhere else
        printf %s "$failed" > $changed.failed
        chown signup:signup $changed.failed
        chmod 660 $changed.failed # the power button's page writes it too
        mv -T $changed.failed ${request}
        exit 1
      fi
      install -m 600 $changed/password $changed.password
      sync $changed.password
      mv $changed.password /var/lib/otium/password
      systemctl restart signup.service # it reads the new passwords at start
      # Reason: the request goes last, because sign-up hands out nothing while it's there
      # Reason: in one step, or a power cut halfway would have the next try change only some of the apps
      rm -rf $changed.done
      mv $changed $changed.done
      rm -r $changed.done
      rm ${request}
    '';
  };
}
