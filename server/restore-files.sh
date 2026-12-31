# Gets the newest copy into $new, for both restores (restore.sh and restore-photos.sh, which this goes in front of). After a
# power cut or a lost connection, run it again: it downloads only what isn't there yet.
log=$(mktemp)

bring_back() { # a file it can't do without, a pattern for all of those, more restic options
  local lost others
  restic restore latest --no-lock "${@:3}" --target $new 2>&1 | tee "$log" && return
  # Reason: a home without one scan beats no home. But only if damage is all that's wrong, and not in what makes it a home
  lost=$(sed -nE 's/^ignoring error for (.+): decrypting blob .* ciphertext verification failed$/\1/p' "$log")
  # Reason: a file that's all gone gets a second error, about the owner it can't be given
  others=$(grep '^ignoring error for ' "$log" | grep -vFf <(sed -nE 's/^(ignoring error for .+: )decrypting blob .*/\1/p' "$log") || true)
  [[ -n $lost && -z $others && -s $1 ]]
  grep -qE '^Fatal: There were [0-9]+ errors$' "$log" # Reason: it says so only after trying every file, not when it died halfway
  if grep -qE "$2" <<< "$lost"; then exit 1; fi
  # For the owner (backup-watch.sh). Reason for deleting: half a file is worse for an app than none
  tee -a $dir/lost <<< "$lost" | while read -r file; do rm -f "${new:?}$file"; done
  touch $dir/damaged
}
