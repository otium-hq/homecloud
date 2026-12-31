# Brings the photos back (photo-backup.sh), after the rest of the home (restore.sh) and while that's in use already. Immich
# stays off until they're all in (backup.nix). A power cut at any point is fine: it starts over with what's here.
dir=/var/lib/otium-backup
new=/var/lib/otium-restore-photos
own=$new/var/lib/otium-photos
saved=/var/lib/otium/immich
login=$(jq -r .owner_login /var/lib/otium/home.json)
export RESTIC_REPOSITORY=$RESTIC_REPOSITORY/photos
trap '[[ $? == 0 ]] || why > $dir/photos-problem; rm -f "$log"' EXIT
cd /
# Reason: right away, because who gets their home back from a drive would unplug it now
[[ -e $dir/coming-told ]] || systemctl start --no-block backup-watch.service

code=0
[[ -e $dir/photos-left ]] || copies=$(restic snapshots --no-lock --json 2> "$log") || code=$?
if [[ -e $dir/photos-left ]]; then # the owner goes on without them (agent-door.sh)
  came=left
  # Reason: a try that stopped halfway can leave half of Immich
  runuser -u postgres -- dropdb --if-exists --force immich
  runuser -u postgres -- createdb --owner=immich immich
  rm -rf /var/lib/immich
elif [[ $code == 10 || ($code == 0 && $(jq length <<< "$copies") == 0) ]]; then # 10: there's no such backup
  came=none
else
  came=all
  # Reason: files move out of here below, and without this mark they'd all be downloaded again
  if [[ ! -e $new/complete ]]; then
    bring_back $own/immich.dump '^/var/lib/otium-photos/'
    mkdir -p $new/var/lib/otium-copy
    mv $own/immich.dump $new/var/lib/otium-copy/
    sync
    touch $new/complete
  fi
  # Reason: the home's password can be newer than this database, and then a phone was signed out since. Immich gets it before
  # anyone can reach it, and signs every phone out (immich-account.sh). One that's already waiting is newer still
  {
    flock 9 # Reason: no sign-out in between, or its new password would be lost
    if [[ ! -e $saved/$login.new ]] && ! cmp -s $own/password "$saved/$login"; then
      install -m 600 "$saved/$login" "$saved/$login.tmp"
      sync "$saved/$login.tmp"
      mv "$saved/$login.tmp" "$saved/$login.new"
    fi
    install -m 600 $own/password "$saved/$login"
  } 9> /run/otium-sign-out.lock
  otium-put-back $new 2>&1 | tee "$log" # so the status can say why
  # Reason: the app only sends photos it doesn't remember sending. Immich's own way to have it forget: then it asks for the
  # server's list again, and sends what isn't on it
  runuser -u postgres -- psql -q -v ON_ERROR_STOP=1 -d immich -c 'UPDATE session SET "isPendingSyncReset" = true'
fi

echo $came > $dir/photos-back # for the owner (backup-watch.sh)
sync
rm -f "${dir:?}"/{photos-coming,photos-problem,photos-most,drive-busy}
rm -rf "${new:?}"
systemctl restart --no-block owner-accounts.service # starts Immich, and opens it once its account is right
systemctl start --no-block backup-watch.service # tells the owner after that
