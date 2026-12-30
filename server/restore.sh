# Brings a home back from its backup, onto a server without one. A power cut at any point is fine: it starts over, and
# restic downloads only what isn't there yet.
dir=/var/lib/otium-backup
new=/var/lib/otium-restore
copy=$new/var/lib/otium-copy
cd /

# Reason: home.json lands last, so if it's there the restore was done and only this file is left over
if [[ -e /var/lib/otium/home.json ]]; then
  rm -f $dir/restoring $dir/problem
  exit
fi

log=$(mktemp)
trap 'rm -f "$log"' EXIT
if ! restic restore latest --no-lock --path /var/lib/otium-copy --target $new 2>&1 | tee "$log"; then
  # Reason: a home without one scan beats no home. But only if damage is all that's wrong, and not in what makes it a home
  lost=$(sed -nE 's/^ignoring error for (.+): decrypting blob .* ciphertext verification failed$/\1/p' "$log")
  # Reason: a file that's all gone gets a second error, about the owner it can't be given
  others=$(grep '^ignoring error for ' "$log" | grep -vFf <(sed -nE 's/^(ignoring error for .+: )decrypting blob .*/\1/p' "$log") || true)
  [[ -n $lost && -z $others && -s $copy/otium/home.json ]]
  grep -qE '^Fatal: There were [0-9]+ errors$' "$log" # Reason: it says so only after trying every file, not when it died halfway
  if grep -qE '^/var/lib/otium-copy/(otium/|signup/|[^/]+$)' <<< "$lost"; then exit 1; fi
  sort -u <<< "$lost" > $dir/lost # for the owner (backup-watch.sh)
  while read -r file; do rm -f "$new$file"; done < $dir/lost # Reason: half a file is worse for an app than none
  touch $dir/damaged
fi

otium-put-back $new

# From here on the backup is this server's: the old one, switched on again, finds this and leaves it alone (backup.sh)
restic unlock --remove-all # the old one may have died holding one
echo moved | restic backup --stdin --stdin-filename otium-moved --tag otium-moved --host "$(cat /etc/machine-id)"

install -m 600 $dir/restoring $dir/sheet
sync
rm -rf /var/lib/otium
mv $copy/otium /var/lib/otium
sync
rm -f $dir/restoring $dir/problem
rm -rf $new
# Everything that waited for a home's values
systemctl start --no-block multi-user.target
