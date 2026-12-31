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

trap 'rm -f "$log"' EXIT
bring_back $copy/otium/home.json '^/var/lib/otium-copy/(otium/|signup/|[^/]+$)' --path /var/lib/otium-copy

otium-put-back $new

# From here on the backup is this server's: the old one, switched on again, finds this and leaves it alone (backup.sh)
restic unlock --remove-all # the old one may have died holding one
echo moved | restic backup --stdin --stdin-filename otium-moved --tag otium-moved --host "$(cat /etc/machine-id)"

install -m 600 $dir/restoring $dir/sheet
# The photos come next, while the home is in use (restore-photos.sh). Reason: with this sheet, because the owner may choose a
# new place meanwhile. Two can't use a drive at once, so no backup until then
install -m 600 $dir/restoring $dir/photos-coming
if [[ $RESTIC_REPOSITORY == /run/otium-drive* ]]; then touch $dir/drive-busy; fi
sync
rm -rf /var/lib/otium
mv $copy/otium /var/lib/otium
sync
rm -f $dir/restoring $dir/problem
rm -rf $new
# Everything that waited for a home's values
systemctl start --no-block multi-user.target
