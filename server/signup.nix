# Phone sign-up, at signup.<domain>: trades the home's one-time token for the phone's sign-ins (signup/signup.py).
{ pkgs, ... }:
let
  cfg = (import ../cfg.nix).signup;
  python = pkgs.python3.withPackages (p: [ p.fastapi p.uvicorn ]);
  # Reason: runs as root and hands over only what sign-up needs; home.json also holds the router's and Wi-Fi's secrets.
  # An app whose password or token isn't there is left out
  settings = pkgs.writeShellScript "signup-settings" ''
    set -euo pipefail
    umask 077
    login=$(${pkgs.jq}/bin/jq -r .owner_login /var/lib/otium/home.json)
    password() { if [[ -e /var/lib/otium/$1 ]]; then cat "/var/lib/otium/$1"; fi; }
    # Nothing about the vault or Immich while it's behind with a new password: it's shut then, and its password isn't the home's
    unless_behind() { [[ -e /var/lib/otium/$1/$login.new ]] || password "$1/$login"; }
    # An app that isn't ready yet has no file, and gets the one password when it is
    differ=false
    for app in matrix paperless radicale wger; do
      file=/var/lib/otium/$app/$login
      [[ ! -e $file ]] || ${pkgs.diffutils}/bin/cmp -s "$file" /var/lib/otium/password || differ=true
    done
    # Reason: Element X takes the keys it finds at its first sign-in. If the home made them later, the phone would be locked out
    ready=true
    if [[ -e /var/lib/otium/matrix/$login ]] && [[ ! -e /var/lib/otium/matrix/$login.recovery || -e /var/lib/otium/matrix/$login.identity-begun ]]; then ready=false; fi
    ${pkgs.jq}/bin/jq --argjson differ $differ --argjson ready $ready --rawfile ntfy <(password ntfy-phone-password) --rawfile matrix <(password "matrix/$login") \
      --rawfile paperless <(password "paperless/$login.token") --rawfile radicale <(password "radicale/$login") \
      --rawfile immich <(unless_behind immich) --rawfile vault <(unless_behind vaultwarden) --rawfile wger <(password "wger/$login.token") '{
      token: .enrol_token,
      passwords_differ: $differ,
      chat_ready: $ready,
      sign_ins: ({
        ntfy: { ntfy_url: "https://ntfy.\(.domain)", ntfy_user: "phone", ntfy_password: $ntfy },
        immich: { immich_url: "https://immich.\(.domain)", immich_user: "\(.owner_login)@\(.domain)" | ascii_downcase, immich_password: $immich },
        matrix: { matrix_url: "https://matrix.\(.domain)", matrix_user: .owner_login, matrix_password: $matrix },
        paperless: { paperless_url: "https://paperless.\(.domain)", paperless_token: $paperless },
        radicale: { radicale_url: "https://radicale.\(.domain)", radicale_user: .owner_login, radicale_password: $radicale },
        vaultwarden: { vaultwarden_url: "https://vault.\(.domain)", vaultwarden_user: "\(.owner_login)@\(.domain)" | ascii_downcase, vaultwarden_password: $vault },
        wger: { wger_url: "https://wger.\(.domain)", wger_token: $wger }
      } | map_values(map_values(rtrimstr("\n"))) | with_entries(select(.value | all(. != ""))))
    }' /var/lib/otium/home.json > /run/signup/settings.json
    chown signup /run/signup/settings.json
  '';
  # Reason: the power button's page has its own user and writes here too; SQLite would keep the file to its owner. Not as
  # root, because sign-up could have put a link here to a file that isn't its own
  shared = pkgs.writeShellScript "signup-shared" ''
    cd /var/lib/signup
    touch signup.db
    for file in signup.db sign-out; do [[ ! -O $file ]] || chmod 660 $file; done
  '';
in
{
  imports = [ ./caddy.nix ./ntfy.nix ./values.nix ];

  users.users.signup = { isSystemUser = true; group = "signup"; };
  users.groups.signup = { };

  systemd.services.signup = {
    wantedBy = [ "multi-user.target" ];
    requires = [ "home-values.service" ];
    wants = [ "docker-ntfy.service" ]; # its start makes the phone's ntfy password
    after = [ "home-values.service" "docker-ntfy.service" "owner-accounts.service" ]; # those make the passwords
    serviceConfig = {
      ExecStartPre = [ "+${settings}" shared ];
      ExecStart = "${python}/bin/python ${../signup}/signup.py /run/signup/settings.json /var/lib/signup/signup.db ${toString cfg.port}";
      User = "signup";
      RuntimeDirectory = "signup";
      StateDirectory = "signup";
      StateDirectoryMode = "2770"; # 2: new files belong to the group, whoever makes them
      UMask = "0007";
      Restart = "on-failure";
      RestartSec = 5;
      # It answers strangers, so it gets nothing it doesn't need
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
      PrivateDevices = true;
      NoNewPrivileges = true;
      CapabilityBoundingSet = "";
      RestrictAddressFamilies = [ "AF_INET" "AF_UNIX" ];
      MemoryMax = "256M";
    };
  };

  services.caddy.virtualHosts."signup.{$DOMAIN}".extraConfig = ''
    request_body {
      max_size 4KB
    }
    reverse_proxy 127.0.0.1:${toString cfg.port}
  '';
}
