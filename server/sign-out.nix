# Signs the old phone out of every service: a new password for each, before a new phone gets any. Sign-up asks for it
# with a file (signup/store.py), because it runs as root and sign-up doesn't. `otium-phone` does the same over SSH.
{ config, lib, pkgs, ... }:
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
    path = map (file: pkgs.callPackage file { }) [ ./immich-account.nix ./matrix-account.nix ./paperless-account.nix ./radicale-account.nix ./vaultwarden-account.nix ./wger-account.nix ] ++ [ pkgs.curl pkgs.diceware pkgs.docker pkgs.jq pkgs.sqlite pkgs.util-linux ];
    startLimitIntervalSec = 0; # never give up
    unitConfig.ConditionPathExists = request; # Reason: another try after it's done would make new passwords again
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
      # Reason: a new phone opens the keys with the new password, so it waits until they're locked with that
      new_chat_password() { new_password matrix && timeout 120 otium-matrix-account keys "$login"; }

      # Its start makes a new password when there's none, and drops the old phone's open connection
      new_ntfy_password() { rm -f /var/lib/otium/ntfy-phone-password && timeout 60 systemctl restart docker-ntfy.service; }

      # Reason: the agents' connectors read the new sign-in when they start. A failure doesn't count: the phone is out, whatever this does
      restart() { systemctl try-restart --no-block "docker-$1.service" || true; }
      new_calendar_password() { new_password radicale || return; restart calendar-mcp; }
      new_health_password() {
        timeout 60 otium-wger-account new-password "$login" < $changed/password || return
        restart wger-mcp
      }

      # Every browser has to ask for the password again, and OpenClaw cuts its open connection. The laptop's own node and
      # Chromium extension have other names, and stay
      forget_browsers() {
        systemctl stop owner-pages.service || return
        # Reason: while OpenClaw is off nobody gets in there, and one that never runs again must not keep the new phone waiting
        if [[ -z $(docker ps -q --filter 'name=^openclaw$') ]]; then
          local db=/var/lib/openclaw/state/state/openclaw.sqlite result=0
          systemctl stop docker-openclaw.service || return # it may be about to start
          [[ ! -e $db ]] || sqlite3 $db "DELETE FROM device_bootstrap_tokens; DELETE FROM device_pairing_paired WHERE client_id = 'openclaw-control-ui'" || result=$?
          systemctl start --no-block docker-openclaw.service # whatever came of it: once it runs, the next try goes the way below
          return $result
        fi
        # Reason: a command while OpenClaw starts can take its database, and then it can't start. The next try is 10 seconds away.
        # Not /readyz, which also says no while the chat is broken, and then a new phone would wait for good
        curl -sf -m 10 -o /dev/null http://127.0.0.1:${toString (import ../cfg.nix).openclaw.port}/startupz || return
        # Reason: a one-time token that nobody used yet would still pair a phone for ten minutes
        timeout 60 docker exec openclaw node --input-type=module -e \
          'await (await import("openclaw/plugin-sdk/device-bootstrap")).clearDeviceBootstrapTokens(); process.exit()' || return
        local list ids id
        # Reason: in two steps, or a list that never came looks like an empty one
        list=$(timeout 60 docker exec openclaw node dist/index.js devices list --json) || return
        ids=$(jq -er '[.paired[] | select(.clientId == "openclaw-control-ui").deviceId] | join(" ")' <<< "$list") || return
        for id in $ids; do timeout 60 docker exec openclaw node dist/index.js devices remove "$id" || return; done
      }

      # Reason: a new phone can't wait for days of photos. Until they're back Immich is off, and takes this password before it opens
      new_photos_password() {
        install -m 600 $changed/password "/var/lib/otium/immich/$login.new"
        [[ -e /var/lib/otium-backup/photos-coming ]] || new_password immich
      }

      # Reason: a vault that can't take it yet is shut, which is enough for a lost phone, and must not keep the new one waiting
      new_vault_password() { new_password vaultwarden || [[ ! -e /run/otium-vault-open ]]; }

      # Reason: one broken app must not leave the lost phone in the others
      sign_out "Mercury's browser" ${if config.systemd.services ? owner-pages then "forget_browsers" else "true" /* no page, nobody to sign out */}
      sign_out vault new_vault_password
      sign_out notifications new_ntfy_password
      sign_out chat new_chat_password
      sign_out documents new_password paperless
      sign_out calendar new_calendar_password
      sign_out health new_health_password
      sign_out photos new_photos_password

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
      # Not when a home whose apps had different passwords gets one for its first phone. Asked as sign-up, whose file it is
      if [[ $(runuser -u signup -- sqlite3 /var/lib/signup/signup.db "SELECT count(*) FROM phones WHERE signed_out AND phone != 'nobody'") -gt 0 ]]; then
        timeout 60 otium-matrix-account notice "$login" "password-$(stat -c %Y /var/lib/otium/password)" \
          "Your home has a new password now. Your other devices will ask for it once. You'll find it on your phone: open OTIUM Setup and tap Show my login. If your old phone is lost and someone could open it, change your most important website passwords too." \
          "Tu casa tiene ahora una contraseña nueva. Tus otros dispositivos te la pedirán una vez. La encuentras en tu teléfono: abre OTIUM Setup y toca Ver mis datos de acceso. Si has perdido el teléfono anterior y alguien podría abrirlo, cambia también las contraseñas de tus sitios web más importantes." || true
      fi
      ${lib.optionalString (config.systemd.services ? owner-pages) "systemctl start --no-block owner-pages.service || true"} # with the new password
      [[ -e /run/otium-vault-open ]] || systemctl restart --no-block owner-accounts.service # it goes on trying
    '';
  };
}
