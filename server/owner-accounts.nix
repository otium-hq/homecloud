# The owner's account in every app, under the login name they chose when they ordered. Runs at every boot and makes only
# what's missing. One password opens them all; it's in /var/lib/otium/password.
{ pkgs, ... }:
let
  cfg = import ../cfg.nix;
  accounts = map (file: pkgs.callPackage file { }) [ ./immich-account.nix ./matrix-account.nix ./paperless-account.nix ./radicale-account.nix ./vaultwarden-account.nix ./wger-account.nix ];
in
{
  imports = [ ./encrypted-chats.nix ./immich.nix ./owner-keys.nix ./paperless.nix ./radicale.nix ./synapse.nix ./values.nix ./vaultwarden.nix ./wger.nix ];

  systemd.services.owner-accounts = {
    description = "Make the owner's account in every app";
    wantedBy = [ "multi-user.target" ];
    requires = [ "home-values.service" ];
    wants = [ "docker-immich.service" "docker-paperless.service" "docker-radicale.service" "docker-synapse.service" "docker-vaultwarden.service" "docker-wger.service" ];
    after = [ "home-values.service" "docker-immich.service" "docker-paperless.service" "docker-radicale.service" "docker-synapse.service" "docker-vaultwarden.service" "docker-wger.service" ];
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
      { ready ${toString cfg.synapse.port}/health && timeout 120 otium-matrix-account create "$login" "$name" \
        && timeout 120 otium-matrix-account keys "$login"; } || failed=1
      # The account that the home itself writes to them with
      { timeout 60 otium-matrix-account create otium "Your home" && timeout 120 otium-matrix-account own-keys otium \
        && timeout 60 otium-matrix-account chat otium "$login"; } || failed=1
      { ready ${toString cfg.paperless.port}/accounts/login/ && timeout 120 otium-paperless-account create "$login" "$name"; } || failed=1
      { ready ${toString cfg.radicale.port}/.web/ && timeout 120 otium-radicale-account create "$login"; } || failed=1
      { ready ${toString cfg.wger.port}/api/v2/version/ && timeout 120 otium-wger-account create "$login" "$name" < password; } || failed=1
      # Off while its photos are still coming back (restore-photos.sh, which starts this again)
      [[ -e /var/lib/otium-backup/photos-coming ]] ||
        { ready ${toString cfg.immich.port}/api/server/ping && timeout 120 otium-immich-account create "$login" "$name" < password; } || failed=1
      { ready ${toString cfg.vaultwarden.port}/alive && timeout 120 otium-vaultwarden-account create "$login" "$name" < password; } || failed=1
      # The vault is shut until it takes the home's new password (vaultwarden-account.sh). It should be seconds, and we go on trying
      new=vaultwarden/$login.new
      if [[ -e $new && $(($(date +%s) - $(stat -c %Y "$new"))) -gt 3600 && ! vaultwarden/told -nt $new ]]; then
        otium-matrix-account notice "$login" "vault-$(stat -c %Y "$new")" \
          "The website passwords you saved are safe, but their vault is closed. It hasn't taken your home's new password yet, and I keep trying. Once it has, Bitwarden asks for that password on your phone and your other devices, and everything is there again. You'll find it on your phone: open OTIUM Setup and tap Show my login." \
          "Las contraseñas de sitios web que guardaste están a salvo, pero su caja fuerte está cerrada. Todavía no ha aceptado la nueva contraseña de tu casa, y lo sigo intentando. Cuando la acepte, Bitwarden te la pedirá en el teléfono y en tus otros dispositivos, y todo volverá a estar ahí. La encuentras en tu teléfono: abre OTIUM Setup y toca Ver mis datos de acceso." &&
          touch vaultwarden/told
      fi
      # Reason: sign-up reads these only when it starts, and an app that was slow to answer comes late
      [[ $(sign_ins) == "$before" ]] || systemctl try-restart --no-block signup.service || true
      exit $failed
    '';
  };
}
