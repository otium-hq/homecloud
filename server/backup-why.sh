# Why a backup or a restore didn't work (backup.sh, which this goes in front of).
why() { # from restic's own words to a person's; damage is noted, so the owner hears it at once
  case $(cat "$log") in
    *"Access Key Id you provided does not exist"* | *"does not match the signature"* | *"Access Denied"*) echo "the storage service refused the key" ;;
    *"bucket does not exist"*) echo "the storage service has no bucket with that name" ;;
    *QuotaExceeded* | *"no space left"* | *InsufficientStorage*) echo "the backup's storage is full" ;;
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
