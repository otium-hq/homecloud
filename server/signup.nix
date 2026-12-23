# Phone sign-up, at signup.<domain>: trades the home's one-time token for the phone's sign-ins (signup/signup.py).
{ pkgs, ... }:
let
  cfg = (import ../cfg.nix).signup;
  python = pkgs.python3.withPackages (p: [ p.fastapi p.uvicorn ]);
  # Reason: runs as root and hands over only what sign-up needs; home.json also holds the router's and Wi-Fi's secrets
  settings = pkgs.writeShellScript "signup-settings" ''
    set -euo pipefail
    umask 077
    ${pkgs.jq}/bin/jq --rawfile ntfy /var/lib/otium/ntfy-phone-password '{
      token: .enrol_token,
      sign_ins: {
        ntfy: { ntfy_url: "https://ntfy.\(.domain)", ntfy_user: "phone", ntfy_password: ($ntfy | rtrimstr("\n")) }
      }
    }' /var/lib/otium/home.json > /run/signup/settings.json
    chown signup /run/signup/settings.json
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
    after = [ "home-values.service" "docker-ntfy.service" ];
    serviceConfig = {
      ExecStartPre = "+${settings}";
      ExecStart = "${python}/bin/python ${../signup/signup.py} /run/signup/settings.json /var/lib/signup/signup.db ${toString cfg.port}";
      User = "signup";
      RuntimeDirectory = "signup";
      StateDirectory = "signup";
      StateDirectoryMode = "0700";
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
