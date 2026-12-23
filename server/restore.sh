# Brings a home back from its backup, onto a server without one. A power cut at any point is fine: it starts over, and
# restic downloads only what isn't there yet.
dir=/var/lib/otium-backup
new=/var/lib/otium-restore
copy=$new/var/lib/otium-copy
cd /

# Reason: home.json lands last, so if it's there the restore was done and only this file is left over
if [[ -e /var/lib/otium/home.json ]]; then
  rm $dir/restoring
  exit
fi

# An app that never gave a copy starts empty; the others still come back
database() { # name, more createdb options
  [[ -e $copy/$1.dump ]] || return 0
  runuser -u postgres -- dropdb --if-exists --force "$1"
  runuser -u postgres -- createdb --owner="$1" "${@:2}" "$1"
  runuser -u postgres -- pg_restore --exit-on-error --no-owner --role="$1" --dbname="$1" < "$copy/$1.dump"
}

put() { # from, to
  [[ -e $1 ]] || return 0
  rm -rf "$2"
  mv "$1" "$2"
}

restic restore latest --no-lock --path /var/lib/otium-copy --target $new

database synapse --template=template0 --encoding=UTF8 --locale=C
database paperless
# Reason: by name, because another release may have given these users other numbers
chown -R synapse:synapse $new/var/lib/synapse/data
for folder in data media consume export; do chown -R paperless:paperless "$new/var/lib/paperless/$folder"; done
chown -R signup:signup $copy/signup
put $new/var/lib/synapse /var/lib/synapse
put $new/var/lib/paperless /var/lib/paperless
# The image runs as node, uid 1000
[[ ! -e $copy/openclaw ]] || chown -R 1000:1000 $copy/openclaw/state
put $copy/openclaw /var/lib/openclaw
put $copy/radicale /var/lib/radicale
put $copy/signup /var/lib/signup

# From here on the backup is this server's: the old one, switched on again, finds this and leaves it alone (backup.sh)
restic unlock --remove-all # the old one may have died holding one
echo moved | restic backup --stdin --stdin-filename otium-moved --tag otium-moved --host "$(cat /etc/machine-id)"

install -m 600 $dir/restoring $dir/sheet
sync
put $copy/otium /var/lib/otium
sync
rm $dir/restoring
rm -rf $new
# Everything that waited for a home's values
systemctl start --no-block multi-user.target
