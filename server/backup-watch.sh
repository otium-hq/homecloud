# Tells the owner once when backups stop, once when they work again, and once if there were never any. The server says it
# itself, in chat, so it works when no agent does. Runs every hour.
dir=/var/lib/otium-backup
login=$(jq -r .owner_login /var/lib/otium/home.json)
now=$(date +%s)
day=86400

tell() { # an id, which Synapse sends only once if we ask again right away; the text
  otium-matrix-account notice "$login" "$1" "$2"
}
age() { echo $((now - $(stat -c %Y "$1"))); }

if [[ ! -e $dir/sheet ]]; then
  if [[ ! -e $dir/reminded && $(age /var/lib/otium/home.json) -gt $((7 * day)) ]]; then
    tell no-backup "Your home has no backup. If its drive dies, your documents, chats and calendar are gone. Ask Mercury to set one up. I won't remind you again."
    touch $dir/reminded
  fi
  exit
fi

# A drive that travels is away for weeks; a storage service never is
limit=3 reason="it never ran"
if grep -q "^RESTIC_REPOSITORY=/run/otium-drive" $dir/sheet; then limit=30 reason="its drive wasn't plugged in"; fi
if [[ -e $dir/problem ]]; then reason=$(cat $dir/problem); fi
good=$dir/last-good
[[ -e $good ]] || good=$dir/sheet # never worked yet, so count from its setup

if [[ $(age $good) -gt $((limit * day)) ]]; then
  if [[ ! -e $dir/warned ]]; then
    tell "stopped-$(stat -c %Y $good)" "Your home hasn't been backed up since $(date -r $good '+%A, %B %-d'). Reason: $reason. I'll tell you when it works again."
    touch $dir/warned
  fi
elif [[ -e $dir/warned ]]; then
  tell "again-$(stat -c %Y $dir/warned)" "Your home is being backed up again."
  rm $dir/warned
fi

if [[ -e $dir/damaged && ! -e $dir/damage-told ]]; then
  tell "damaged-$(stat -c %Y $dir/damaged)" "Part of your home's backup is damaged and may not come back in a restore. Ask Mercury to set up a backup somewhere new."
  touch $dir/damage-told
fi
