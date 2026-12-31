# otium-photo-backup    Immich's photos, videos and database, in a backup of their own: the folder photos inside the home's,
#                       opened by the same sheet. Runs after each backup of the home (backup.nix)
# Reason: a first upload can take days, and nobody can delete old copies while someone uploads. In one backup, the rest of
# the home would wait for the photos.
umask 077
dir=/var/lib/otium-backup
own=/var/lib/otium-photos # what goes along with Immich's folder
login=$(jq -r .owner_login /var/lib/otium/home.json)
hour=3600
export RESTIC_REPOSITORY=$RESTIC_REPOSITORY/photos RESTIC_PROGRESS_FPS=0.2
[[ -s /var/lib/otium/immich/$login ]] || exit 0 # no account in Immich yet, so no photos
if [[ -e $dir/photos-left ]]; then # by agent-door.sh, when the ones there couldn't come back
  # Reason: clearing out old copies there would take those photos in time, and restic skips what it believes is there,
  # damaged or not
  [[ -e $dir/photos-behind ]] || touch $dir/photos-behind
  echo "the photos from before are still there, so yours need a new place" > $dir/photos-problem
  exit
fi
mkdir -p $own
log=$own/log
: > $log

ended() {
  local code=$?
  rm -f "${percent:?}"
  [[ $code != 0 ]] || return 0
  cat $log >&2
  # Reason: with --json, restic's last words are in JSON too
  sed -i -E 's/^\{"message_type":"exit_error".*"message":"(.*)"\}$/\1/' $log
  why > $dir/photos-problem
}
trap ended EXIT
trap 'trap - EXIT; rm -f "${percent:?}"; exit 1' TERM # someone stopped it, which is nothing to tell the owner

quiet() { restic "$@" > /dev/null 2> $log; } # $log only ever has the last command's words

copy_database() {
  # Reason: the password and the database that knows it must be from the same moment, so no sign-out in between
  flock 9
  runuser -u postgres -- pg_dump -Fc -Z0 immich > $own/immich.dump.tmp 2> $log
  mv $own/immich.dump.tmp $own/immich.dump
  install -m 600 "/var/lib/otium/immich/$login" $own/password
}

upload() {
  local most
  restic backup --json $own/immich.dump $own/password /var/lib/immich 2> $log |
    jq --unbuffered -r 'select(.message_type == "status") | "\(.bytes_done // 0) \((.percent_done // 0) * 100 | floor)"' |
    while read -r bytes part; do
      echo "$part" > $percent
      # Its time says when the upload last got further. One that starts over first passes what's already there
      most=$(cat $dir/photos-most 2> /dev/null) || true
      if ((bytes > ${most:-0})); then echo "$bytes" > $dir/photos-most; fi # :-0 because a power cut can leave it empty
    done
}

[[ -e $dir/photos-behind ]] || touch $dir/photos-behind # since when something may be missing there
while :; do
  began=$SECONDS
  # Reason: the database first. A photo that comes in after it is only a file nobody knows; the other way round, Immich
  # would know a photo that has no file
  copy_database 9> /run/otium-sign-out.lock
  quiet cat config || { [[ $? == 10 ]] && quiet init; } # 10: there's none yet
  quiet unlock # Reason: a power cut while old copies are being deleted leaves a lock
  upload
  rm -f "${dir:?}/photos-most" "${percent:?}"
  touch -r $own/immich.dump $dir/photos-good
  quiet forget --prune "${KEEP[@]}"
  # Reason: after a long upload there are new photos. Only when they're in as well may the owner delete the originals
  ((SECONDS - began > hour)) || break
done
rm -f "${dir:?}"/{photos-behind,photos-problem}

# Once a week, read some of it back (like backup.sh)
if [[ -z $(find $dir/photos-read-back -mtime -7 2> /dev/null) ]]; then
  quiet check --read-data-subset=500M
  touch $dir/photos-read-back
fi
