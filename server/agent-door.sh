# Runs as root for one request from the agents' container: a word, then a line per input. Any agent may be tricked into
# asking, so the worst it can get is a status line, one more backup, a proposal that the owner turns down, or an
# Immich without the photos that don't come back anyway.
exec 2>&1
request=$(head -c 1024)
{ read -r word; read -r endpoint; read -r bucket; } <<< "$request"$'\n\n' || true
asked=/run/agent-door-asked

# Reason: restic's own words can hold an address or worse, and an agent has no use for them
status() {
  local hidden='something unexpected went wrong; the server itself can tell the owner what'
  answer=$(otium-backup status 2>&1 | sed "s/restic says:.*\. Last backed up/$hidden. Last backed up/; s/restic says:.*/$hidden/")
  echo "$answer"
  [[ $answer != *"no backup is set up"* ]] || echo "$SETUP"
}

case $word in
  status) status ;;
  now)
    if [[ ! -e /var/lib/otium-backup/sheet ]]; then
      status
    elif [[ -n $(find $asked -mmin -60 2>/dev/null) ]]; then
      echo "no: an agent already asked for one in the last hour; the server makes one every hour anyway"
    else
      touch $asked
      systemctl start --no-block restic-backups-home.service
      echo "yes: it's starting; ask for the status in a few minutes"
    fi
    ;;
  propose) otium-backup propose "$endpoint" "$bucket" && echo "$SETUP" ;;
  without-photos)
    # Reason: photos-warned is there once the server told the owner (backup-watch.sh). Before that, they may be on their way
    if [[ -e /var/lib/otium-backup/photos-coming && -e /var/lib/otium-backup/photos-warned ]]; then
      touch /var/lib/otium-backup/photos-left
      systemctl restart --no-block restore-photos.service
      echo "yes: Immich opens in a few minutes, without the photos from before. Their backup stays as it is, and new photos need a new place"
    else
      echo "no: only when the photos couldn't come back for a day"
    fi
    ;;
  *) echo "no: only status, now, propose and without-photos" ;;
esac || true # it said why
