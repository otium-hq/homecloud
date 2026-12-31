# otium-put-back FOLDER    put the databases and files of the copy in FOLDER in place, for the restore and the updater. The
#                          apps must be off. After a power cut, run it again: a folder that's in place is gone from FOLDER.
# The passwords and home.json are the caller's to put back, last: they say that the rest is done.
new=$1
copy=$new/var/lib/otium-copy
cd /

# An app that never gave a copy starts empty; the others still come back
database() { # name, more createdb options
  [[ -e $copy/$1.dump ]] || return 0
  runuser -u postgres -- dropdb --if-exists --force "$1"
  runuser -u postgres -- createdb --owner="$1" "${@:2}" "$1"
  # Reason: only a superuser may make Immich's extensions, so Postgres's own user does, and the copy's CREATE EXTENSION IF
  # NOT EXISTS passes them by. Their comments are only the extension owner's to write, and a comment is never data
  if [[ $1 == immich ]]; then runuser -u postgres -- psql -q -v ON_ERROR_STOP=1 --single-transaction -d immich -f "$IMMICH_SQL"; fi
  runuser -u postgres -- pg_restore --exit-on-error --no-owner --no-comments --role="$1" --dbname="$1" < "$copy/$1.dump"
}

put() { # from, to
  [[ -e $1 ]] || return 0
  rm -rf "$2"
  mv "$1" "$2"
}

own() { # user, its folder
  [[ ! -e $2 ]] || chown -R "$1:$1" "$2"
}

# Reason: these keys would be ahead of the chats that come back. The home's accounts sign in as new devices instead
rm -rf /var/lib/otium-chat
database synapse --template=template0 --encoding=UTF8 --locale=C
database paperless
database wger
database vaultwarden
database immich
# Reason: by name, because another release may have given these users other numbers
own synapse "$new/var/lib/synapse/data"
for folder in data media consume export; do own paperless "$new/var/lib/paperless/$folder"; done
own wger "$new/var/lib/wger/media"
own vaultwarden "$new/var/lib/vaultwarden/data"
own immich "$new/var/lib/immich/data"
own signup "$copy/signup"
own 1000 "$copy/openclaw/state" # the image runs as node, uid 1000
put "$new/var/lib/synapse" /var/lib/synapse
put "$new/var/lib/paperless" /var/lib/paperless
put "$new/var/lib/wger" /var/lib/wger
put "$new/var/lib/vaultwarden" /var/lib/vaultwarden
put "$new/var/lib/immich" /var/lib/immich
put "$copy/openclaw" /var/lib/openclaw
put "$copy/radicale" /var/lib/radicale
put "$copy/signup" /var/lib/signup
