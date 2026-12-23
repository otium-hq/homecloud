# Radicale, the home's calendars and contacts, at radicale.<domain>. Each person sees only their own. Everything is in
# /var/lib/radicale: the collections, and the logins that radicale-account.sh writes.
{ lib, pkgs, ... }:
let
  cfg = (import ../cfg.nix).radicale;
  image = import ./load-image.nix { inherit pkgs; image = cfg.image; };
  dir = "/var/lib/radicale";
  radicaleConfig = pkgs.writeText "radicale.conf" (lib.generators.toINI { } {
    server.hosts = "0.0.0.0:5232"; # inside the container; docker publishes it on the home's loopback only
    auth = { type = "htpasswd"; htpasswd_filename = "/logins/users"; htpasswd_encryption = "bcrypt"; };
    rights.type = "owner_only";
    storage.filesystem_folder = "/var/lib/radicale/collections";
  });
  prepare = pkgs.writeShellScript "radicale-prepare" ''
    # Reason: the image runs as radicale, uid 1000
    install -d -m 700 -o 1000 -g 1000 ${dir}/data ${dir}/logins
    [[ -e ${dir}/logins/users ]] || install -m 600 -o 1000 -g 1000 /dev/null ${dir}/logins/users
  '';
in
{
  imports = [ ./caddy.nix ./docker.nix ./values.nix ];

  virtualisation.oci-containers.containers.radicale = {
    image = image.ref;
    pull = "never"; # it ships inside our image
    cmd = [ "--config" "/etc/radicale/config" ];
    ports = [ "127.0.0.1:${toString cfg.port}:5232" ];
    volumes = [
      "${radicaleConfig}:/etc/radicale/config:ro"
      "${dir}/data:/var/lib/radicale"
      # Reason: the folder, not the file; a mounted file keeps its old content after a rename, old passwords included
      "${dir}/logins:/logins:ro"
    ];
  };
  systemd.services.docker-radicale = {
    requires = [ "home-values.service" ];
    after = [ "home-values.service" ];
    serviceConfig = { StateDirectory = "radicale"; ExecStartPre = [ image.load prepare ]; };
  };

  services.caddy.virtualHosts."radicale.{$DOMAIN}".extraConfig = "reverse_proxy 127.0.0.1:${toString cfg.port}";
}
