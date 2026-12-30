# wger, the home's readings, workouts and food, at wger.<domain>. Pictures are in /var/lib/wger/media, the rest in Postgres.
{ lib, pkgs, ... }:
let
  cfg = (import ../cfg.nix).wger;
  image = import ./load-image.nix { inherit pkgs; image = cfg.image; };
  dir = "/var/lib/wger";
  env = "/run/otium-wger/env";
  uid = 8011;
  prepare = pkgs.writeShellApplication {
    name = "wger-prepare";
    runtimeInputs = [ pkgs.coreutils pkgs.docker pkgs.gnugrep pkgs.openssl ];
    text = ''
      umask 077
      if [[ ! -s ${dir}/secret-key ]]; then
        openssl rand -hex 32 > ${dir}/secret-key.tmp
        sync ${dir}/secret-key.tmp
        mv ${dir}/secret-key.tmp ${dir}/secret-key
      fi
      # wger's own phone app stays signed in with these. The two settings are only there because wger's command won't run without
      if [[ ! -s ${dir}/jwt-keys ]]; then
        docker run --rm --network none -e DJANGO_DB_ENGINE=django.db.backends.postgresql -e DJANGO_DB_DATABASE=none ${image.ref} \
          python3 manage.py generate-jwt-keys | grep -E '^JWT_(PRIVATE|PUBLIC)_KEY=' > ${dir}/jwt-keys.tmp
        sync ${dir}/jwt-keys.tmp
        mv ${dir}/jwt-keys.tmp ${dir}/jwt-keys
      fi
      # Reason: wger writes these and Caddy serves them; the 2 hands every new file to Caddy's group
      for folder in media static; do install -d -m 2750 -o wger -g caddy ${dir}/$folder; done
      printf '%s\n' "SITE_URL=https://wger.$DOMAIN" "CSRF_TRUSTED_ORIGINS=https://wger.$DOMAIN" "TIME_ZONE=$TZ" \
        "SECRET_KEY=$(cat ${dir}/secret-key)" > ${env}
      cat ${dir}/jwt-keys >> ${env}
    '';
  };
  # Reason: a new wger has an admin whose password is in its docs, so that goes before the first page is served.
  # wger-account.sh deletes the account; here it would be the only one, and wger would set itself up again
  start = pkgs.writeShellScript "wger-start" ''
    set -e
    wger bootstrap --no-process-static
    python3 manage.py shell -v 0 -c "
    from django.contrib.auth.models import User
    for admin in User.objects.filter(username='admin'):
        admin.set_unusable_password()
        admin.save()"
    exec /home/wger/entrypoint.sh
  '';
in
{
  imports = [ ./caddy.nix ./docker.nix ./values.nix ];

  # Reason: Postgres knows wger by its user id. The image's own is 1000, which other containers have too
  users.users.wger = { isSystemUser = true; group = "wger"; inherit uid; };
  users.groups.wger = { };
  services.postgresql = {
    enable = true;
    ensureDatabases = [ "wger" ];
    ensureUsers = [ { name = "wger"; ensureDBOwnership = true; } ];
  };

  virtualisation.oci-containers.containers.wger = {
    image = image.ref;
    pull = "never"; # it ships inside our image
    user = "${toString uid}:1000"; # the image's group, which may read its program
    cmd = [ "bash" "/start" ];
    ports = [ "127.0.0.1:${toString cfg.port}:8000" ];
    volumes = [
      "${start}:/start:ro"
      "${dir}/media:/home/wger/media"
      "${dir}/static:/home/wger/static"
      "/run/postgresql:/run/postgresql"
    ];
    environmentFiles = [ env ];
    environment = {
      HOME = "/home/wger";
      DJANGO_DB_ENGINE = "django.db.backends.postgresql";
      DJANGO_DB_HOST = "/run/postgresql";
      DJANGO_DB_DATABASE = "wger";
      DJANGO_DB_USER = "wger";
      DJANGO_DEBUG = "False";
      DJANGO_PERFORM_MIGRATIONS = "True";
      WGER_USE_GUNICORN = "True";
      GUNICORN_CMD_ARGS = "--threads 4"; # threads, not workers: they share the cache that counts wrong passwords
      ALLOW_REGISTRATION = "False";
      ALLOW_GUEST_USERS = "False";
      WGER_OWN_HOME = "True";
      WGER_SOURCE_URL = "https://github.com/otium-hq/wger"; # it's a changed wger, and its licence wants our code offered
      X_FORWARDED_PROTO_HEADER_SET = "True";
      # Reason: ten wrong passwords lock an address out, and without this everybody has Caddy's, the owner too. Caddy puts
      # exactly one address here, so wger's own proxy count of 0 is right
      AXES_IPWARE_META_PRECEDENCE_ORDER = "HTTP_X_FORWARDED_FOR";
    };
  };
  systemd.services.docker-wger = {
    requires = [ "home-values.service" "postgresql.target" ];
    after = [ "home-values.service" "postgresql.target" ];
    serviceConfig = {
      EnvironmentFile = "/run/otium/home.env";
      RuntimeDirectory = "otium-wger";
      StateDirectory = "wger";
      # Reason: wger and Caddy must pass through to their folders
      StateDirectoryMode = "0711";
      ExecStartPre = [ image.load (lib.getExe prepare) ];
    };
  };

  systemd.services.wger-pictures = {
    wantedBy = [ "multi-user.target" ];
    requires = [ "docker-wger.service" ];
    after = [ "docker-wger.service" ];
    path = [ pkgs.docker ];
    script = ''
      done=${dir}/pictures
      if [[ -e $done && $(< $done) == "${image.ref}" ]]; then exit 0; fi
      docker exec wger python3 manage.py shell -v 0 -c "$(< ${./exercise-pictures.py})"
      echo "${image.ref}" > $done
    '';
    serviceConfig = { Type = "oneshot"; Restart = "on-failure"; RestartSec = 30; };
  };

  # Reason: wger leaves its pictures and styles to the web server in front of it
  services.caddy.virtualHosts."wger.{$DOMAIN}".extraConfig = ''
    @files path /static/* /media/*
    handle @files {
      root ${dir}
      file_server
    }
    # wger advertises itself to whoever isn't signed in. The owner gets the sign-in instead, in the same language
    @ad path_regexp ad ^/([\w-]+)/software/features$
    redir @ad /{re.ad.1}/dashboard
    handle {
      reverse_proxy 127.0.0.1:${toString cfg.port}
    }
  '';
}
