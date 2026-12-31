# Vaultwarden, the home's passwords for websites, at vault.<domain>, for Bitwarden's apps. Logins are in Postgres; attachments
# and the key that signs its sessions in /var/lib/vaultwarden.
{ config, pkgs, ... }:
let
  cfg = (import ../cfg.nix).vaultwarden;
  image = import ./load-image.nix { inherit pkgs; image = cfg.image; };
  dir = "/var/lib/vaultwarden";
  env = "/run/otium-vaultwarden/env";
  uid = 8012;
  prepare = pkgs.writeShellScript "vaultwarden-prepare" ''
    ${pkgs.coreutils}/bin/install -d -m 700 -o vaultwarden -g vaultwarden ${dir}/data
    echo "DOMAIN=https://vault.$DOMAIN" > ${env}
  '';
in
{
  imports = [ ./caddy.nix ./docker.nix ./values.nix ];

  users.users.vaultwarden = { isSystemUser = true; group = "vaultwarden"; inherit uid; };
  users.groups.vaultwarden.gid = uid;
  services.postgresql = {
    enable = true;
    ensureDatabases = [ "vaultwarden" ];
    ensureUsers = [ { name = "vaultwarden"; ensureDBOwnership = true; } ];
  };

  virtualisation.oci-containers.containers.vaultwarden = {
    image = image.ref;
    pull = "never"; # it ships inside our image
    user = "${toString uid}:${toString uid}";
    ports = [ "127.0.0.1:${toString cfg.port}:80" ];
    volumes = [ "${dir}/data:/data" "/run/postgresql:/run/postgresql" ];
    environmentFiles = [ env ];
    environment = {
      # Reason: Postgres knows us by our user id on its socket, so there's no password to keep
      DATABASE_URL = "postgresql:///vaultwarden?host=/run/postgresql&user=vaultwarden";
      # Reason: it allows each address a few sign-ins a minute. Without this they'd all be Caddy's, and one stranger who
      # guesses would keep the owner out
      IP_HEADER = "X-Forwarded-For";
      # Reason: the home signs in to see whether a new password works. At one a minute, as it comes, a few tries in a row would
      # make a good password look like a bad one. Nobody guesses five random words at one a second either
      LOGIN_RATELIMIT_SECONDS = "1";
      EMERGENCY_ACCESS_ALLOWED = "false"; # another person could set a password that the home doesn't know
      PASSWORD_HINTS_ALLOWED = "false";
    };
  };
  systemd.services.docker-vaultwarden = {
    requires = [ "home-values.service" "postgresql.target" ];
    after = [ "home-values.service" "postgresql.target" ];
    serviceConfig = {
      EnvironmentFile = "/run/otium/home.env";
      RuntimeDirectory = "otium-vaultwarden";
      StateDirectory = "vaultwarden";
      ExecStartPre = [ image.load prepare ];
    };
  };

  services.caddy.virtualHosts."vault.{$DOMAIN}".extraConfig = ''
    # Reason: the home can only give the vault a new password while it knows the old one. One changed in Bitwarden's app, a
    # second step or new keys would lock it out for good, and Mercury's browser with it. What the apps need for every day stays open
    @home_only {
      path /api/accounts* /api/two-factor* /identity/accounts/register*
      not method GET HEAD OPTIONS
      not path /api/accounts/avatar /api/accounts/key-management/user-key-id /api/accounts/profile /api/accounts/request-otp /api/accounts/security-stamp /api/accounts/verify-otp /api/accounts/verify-password
    }
    # vaultwarden-account.sh writes the file once the account opens with the home's password, and takes it away for a new one.
    # Reason: a lost phone knows the old one
    @open file {
      root /run
      try_files otium-vault-open
    }
    handle @home_only {
      header Content-Type application/json
      respond `{"message": "Your home looks after this account, so that can't be changed here."}` 403
    }
    handle @open {
      reverse_proxy 127.0.0.1:${toString cfg.port}
    }
    handle {
      respond 503
    }
  '';
}
