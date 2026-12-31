# What the owner hears about their photos' backup (server/backup-watch.sh), from the files the others leave for it. Run it
# in the repo's folder; needs jq.
set -euo pipefail
root=$(mktemp -d)
dir=$root/var/lib/otium-backup
back=$root/var/lib/otium-restore-photos

home() { # a new one, with these files in its backup's folder
  rm -rf "${root:?}/var"
  mkdir -p $dir $back $root/var/lib/otium
  echo '{"owner_login": "ada"}' > $root/var/lib/otium/home.json
  echo RESTIC_REPOSITORY=s3:x > $dir/sheet
  touch $dir/last-good
  for file in "$@"; do touch "$dir/$file"; done
}

hears() { # what this shows, then each piece of the message; none for silence
  local got
  got=$(bash -e <<< '
    otium-matrix-account() { echo "$4"; [[ -n $5 ]]; }
    df() { printf "Avail\n100\n"; }
    '"$(cat server/spanish.sh server/backup-watch.sh | sed "s|/var/lib/|$root&|g")")
  [[ $# -gt 1 || -z $got ]] || { echo "$1: it said: $got"; exit 1; }
  for words in "${@:2}"; do [[ $got == *"$words"* ]] || { echo "$1: no '$words' in: ${got:-nothing}"; exit 1; }; done
  echo "ok: $1"
}

home photos-behind
touch -d "2 hours ago" $dir/photos-behind
hears "a long upload: keep the originals" "Keep the originals"
hears "once"
rm $dir/photos-behind
hears "all there: they can go" "All the photos in Immich are in your backup now"

home photos-behind photos-most
touch -d "10 days ago" $dir/photos-behind
hears "an upload that gets further" "Keep the originals"
touch -d "4 days ago" $dir/photos-most
echo "the storage service doesn't answer" > $dir/photos-problem
hears "one that doesn't, after 3 days" "haven't been backed up since" "doesn't answer"

home photos-coming drive-busy
hears "photos from a drive: leave it plugged in, said at once" "Your home is back" "Leave the drive plugged in"
hears "once"

home photos-coming coming-told photos-warned
touch -d "2 days ago" $dir/photos-coming
echo "part of the backup is damaged" > $dir/photos-problem
echo beach > $back/beach
hears "photos that get further, whatever happened before"
[[ ! -e $dir/photos-problem ]] || { echo "the old reason is still there"; exit 1; }
# Reason: with this one there, an agent could throw away photos that are on their way (agent-door.sh)
[[ ! -e $dir/photos-warned ]] || { echo "it still counts as stopped"; exit 1; }
touch -d "2 days ago" $dir/photos-most
echo "part of the backup is damaged" > $dir/photos-problem # just now, by the newest try
hears "photos that don't come back for a day" "can't come back" "is damaged" "Immich stays closed" "ask Mercury"
hears "once"

home photos-coming photos-warned coming-told
rm $dir/photos-coming
echo left > $dir/photos-back
hears "going on without them" "The photos in your old backup stay there untouched" "sends again" "new place"
[[ ! -e $dir/photos-warned ]] || { echo "the next warning wouldn't come"; exit 1; }
