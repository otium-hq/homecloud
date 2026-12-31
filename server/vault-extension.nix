# Bitwarden's extension in Mercury's browser, signed in to the home's vault: it fills in the owner's logins, and a login that
# Mercury saves is on the owner's devices too.
{ pkgs, ... }:
let
  cfg = import ../cfg.nix;
  version = "2026.11.3";
  extension = pkgs.runCommand "bitwarden-extension" {
    src = pkgs.fetchurl {
      url = "https://github.com/bitwarden/clients/releases/download/browser-v${version}/oss-dist-chrome-${version}.zip";
      sha256 = "3fef9dcd27838b46ca1c79c874b917cbaa63609d7a2533d9683d739060b2ba45";
    };
    nativeBuildInputs = [ pkgs.gnutls pkgs.go-crx3 pkgs.openssl pkgs.unzip ];
  } ''
    mkdir -p $out/install $out/policy
    unzip -q $src -d bitwarden
    find bitwarden -name '*.map' -delete # only for whoever develops it, and most of its size
    # Reason: Chromium names an extension after the key that signed it, and only installs a signed one. The name has to stay the
    # same, or the next release would bring a second Bitwarden that's signed out. Nobody else installs it, so the key is no secret
    certtool --generate-privkey --key-type=rsa --provable --bits=2048 --hash=SHA256 --no-text --pkcs8 --password= --outfile key.pem \
      --seed="$(printf 'otium bitwarden extension 1.' | sha256sum | cut -c1-56)"
    crx3 pack bitwarden -p key.pem -o $out/bitwarden.crx
    id=$(openssl pkey -in key.pem -pubout -outform DER | sha256sum | cut -c1-32 | tr 0-9a-f a-p)
    echo '{"external_crx": "/bitwarden/bitwarden.crx", "external_version": "${version}"}' > $out/install/$id.json
    echo '{"PasswordManagerEnabled": false}' > $out/policy/otium.json # one place for logins, not two
    echo $id > $out/id
  '';
in
{
  imports = [ ./openclaw.nix ./vaultwarden.nix ];

  virtualisation.oci-containers.containers.openclaw.volumes = [
    "${extension}:/bitwarden:ro"
    "${extension}/install:/usr/share/chromium/extensions:ro"
    "${extension}/policy:/etc/opt/chrome_for_testing/policies/managed:ro"
  ];

  systemd.services.vault-browser = {
    description = "Start Mercury's browser, signed in to the vault";
    wantedBy = [ "docker-openclaw.service" ]; # so again after each of its starts
    requires = [ "home-values.service" ];
    after = [ "home-values.service" "docker-openclaw.service" "owner-accounts.service" ];
    path = [ pkgs.curl pkgs.diffutils pkgs.docker pkgs.jq pkgs.postgresql pkgs.util-linux ];
    startLimitIntervalSec = 0; # never give up
    # Reason: while the vault is shut nobody can sign in, and vault-browser.path starts this again when it opens
    unitConfig.ConditionPathExists = "/run/otium-vault-open";
    serviceConfig = { Type = "oneshot"; EnvironmentFile = "/run/otium/home.env"; Restart = "on-failure"; RestartSec = 60; };
    script = ''
      login=$(jq -r .owner_login /var/lib/otium/home.json)
      cd /var/lib/otium/vaultwarden
      # Nothing to do while the browser runs with today's sign-in
      if cmp -s "$login" in-browser && [[ -n $(find in-browser -mmin -1440) ]] &&
        docker exec openclaw curl -sf -m 5 -o /dev/null http://127.0.0.1:18800/json/version; then exit; fi
      # Reason: see copy.sh
      curl -sSf -m 10 -o /dev/null --retry 60 --retry-delay 2 --retry-max-time 180 --retry-all-errors http://127.0.0.1:${toString cfg.openclaw.port}/startupz
      # Reason: without internet or a certificate the browser would start every minute for nothing
      docker exec openclaw curl -sSf -m 10 -o /dev/null "https://vault.$DOMAIN/alive"
      user=$(runuser -u vaultwarden -- psql -qAtd vaultwarden -c "SELECT uuid FROM users WHERE email = '$login@$DOMAIN'")
      cmp -s "$login" in-browser && again=false || again=true
      umask 077
      cp "$login" in-browser.new
      # Reason: the password goes on stdin, where no other user on the server can read it
      jq -n --rawfile password in-browser.new --arg id "$(cat ${extension}/id)" --arg user "$user" --arg email "$login@$DOMAIN" --argjson again $again \
        '{ $id, vault: "https://vault.\(env.DOMAIN)", $user, $email, password: ($password | rtrimstr("\n")), $again }' |
        timeout 300 docker exec -i openclaw node --input-type=module -e "$(cat ${./vault-signin.mjs})"
      mv in-browser.new in-browser
    '';
  };
  # Again whenever the vault opens, so with a new password too. The timer is for a browser that crashed
  systemd.paths.vault-browser = { wantedBy = [ "multi-user.target" ]; pathConfig.PathChanged = "/run/otium-vault-open"; };
  systemd.timers.vault-browser = { wantedBy = [ "timers.target" ]; timerConfig.OnCalendar = "*:0/10"; };
}
