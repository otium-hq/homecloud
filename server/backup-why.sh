# What the backup says: why it or a restore didn't work, and how the photos are doing. It goes in front of the scripts that
# need it (backup.nix).
percent=/run/otium-photos-percent # how much of the photos is there, while they're being copied

why() { # from restic's own words to a person's; damage is noted, so the owner hears it at once
  case $(cat "$log") in
    *"Access Key Id you provided does not exist"* | *"does not match the signature"* | *"Access Denied"*) echo "the storage service refused the key" ;;
    *"bucket does not exist"*) echo "the storage service has no bucket with that name" ;;
    *QuotaExceeded* | *"cap exceeded"* | *"no space left"* | *InsufficientStorage*) echo "the backup's storage is full" ;;
    *"ciphertext verification failed"* | *"does not match"* | *"invalid data returned"*) touch $dir/damaged; echo "part of the backup is damaged" ;;
    *"lives on another server"*) echo "this home lives on another server now, so this one no longer backs up; switch it off" ;;
    *"already locked"*) echo "a backup is running there; try again in a few minutes" ;;
    *"wrong password"*) echo "the password doesn't open that backup" ;;
    *"no backup drive is plugged in"*) echo "no backup drive is plugged in, or this server can't read it" ;;
    *"no such host"* | *"connection refused"* | *"no route to host"* | *"i/o timeout"* | *unreachable*) echo "the storage service doesn't answer" ;;
    *"repository does not exist"* | *"unable to open config file"*) echo "there's no backup there" ;;
    # Reason: after an error it didn't expect, restic prints a page of its own code, so the last line says nothing
    *) echo "restic says: $(grep -m 1 -E '^(Fatal:|unable to )' "$log" || tail -n 1 "$log")" ;;
  esac
}

photos() { # how their own backup is doing, for the status (photo-backup.sh and restore-photos.sh write these files)
  local problem part
  problem=$(cat $dir/photos-problem 2> /dev/null) || true
  part=$(cat $percent 2> /dev/null) || true
  if [[ -e $dir/photos-coming ]]; then
    echo ". Photos: still coming back${problem:+, but $problem}"
  elif [[ (-n $part || -z $problem) && -e $dir/photos-behind && (! -e $dir/photos-good || -n $(find $dir/photos-behind -mmin +60)) ]]; then
    echo ". Photos: ${part:-0}% copied so far; keep the originals until all of them are"
  elif [[ -n $problem ]]; then
    echo ". Photos: $problem. Last backed up: $(date -r $dir/photos-good '+%F %H:%M' 2> /dev/null || echo never)"
  elif [[ -e $dir/photos-good ]]; then
    echo ". Photos: all backed up $(date -r $dir/photos-good '+%F %H:%M')"
  fi
}
