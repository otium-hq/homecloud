# Runs as root for one request from the agents' container: a word, then a line per input. Any agent may be tricked into
# asking, so the worst it can get is a status line, one more backup, a proposal that the owner turns down, an Immich
# without the photos that don't come back anyway, or by day the update that comes tonight.
exec 2>&1
request=$(head -c 1024)
{ read -r word; read -r first; read -r second; } <<< "$request"$'\n\n' || true
asked=/run/agent-door-asked

setup() { # where the owner sets a backup up. The agents know it from here only
  echo "To set it up, the owner opens https://openclaw.$DOMAIN/backup on their phone and signs in with the home's password. Online:" \
    "there they type the master key of their Backblaze account, and the home makes its own storage with it. Or they plug a USB drive" \
    "into the server and pick it there. Then the page shows the recovery sheet, for them to keep on the phone."
}

# Reason: restic's own words can hold an address or worse, and an agent has no use for them
status() {
  local hidden='something unexpected went wrong; the server itself can tell the owner what'
  answer=$(otium-backup status 2>&1 | sed "s/restic says:.*\. Last backed up/$hidden. Last backed up/; s/restic says:.*/$hidden/")
  echo "$answer"
  case $answer in
    *"no backup is set up"*) setup ;;
    *) echo "For another place, or the recovery sheet, the owner opens https://openclaw.$DOMAIN/backup and signs in with the home's password." ;;
  esac
}

home=/var/lib/otium-update router=/var/lib/otium/router-update.json # their notes: update.sh, ../router/update.sh

# These two set found, what there is to say; unit, which puts the newer one on, empty when there's none; and away, what's gone then.
# Reason: they only read notes, because looking must not start anything: a router's image gets two tries, ever
look_home() {
  if [[ ! -e /etc/otium-release ]]; then found=$NO_UPDATES; return; fi
  found="this home runs release $(< /etc/otium-release)"
  if [[ -e $home/next ]]; then
    found+=", and $(< $home/next/etc/otium-release) is here and comes tonight by itself"
    unit=update-install.service asked=$home/asked
    away="the home and its apps"
  else
    found+=", and there's nothing newer for it; it asks every 6 hours"
  fi
  if [[ -s $home/failed ]]; then found+=". Release $(tail -n 1 $home/failed) didn't work here, so it went back"; fi
  if [[ -s $home/blocked ]]; then found+=". The last try didn't start: $(sed -n '$s/.*no update: //p' $home/blocked)"; fi
  if [[ -e /var/lib/otium-backup/photos-coming ]]; then unit=""; found+=". It waits until the photos are back from the backup"; fi
}

look_router() {
  if [[ ! -e /run/otium/router.json ]]; then found="the server sees no OTIUM router right now"; return; fi
  if jq -e '.internet == "not-ours"' /run/otium/router.json > /dev/null; then
    found="the router was set up by another home, so this one can't update it. If no other home uses it, the owner can reset it: hold its reset button for 10 seconds while it's on. That erases everything on it, and this home sets it up again within a few minutes"
    return
  fi
  local image newest state
  read -r image newest state <<< "$(jq -r '"\(.image) \(.newest) \(if .update then "ready" elif .newest > .image then "refused" else "newest" end)"' /run/otium/router.json)"
  found="the router runs image $image"
  case $state in
    ready)
      found+=", and $newest is here and comes tonight by itself"
      unit=update-router.service asked=/var/lib/otium/router-asked
      away="Wi-Fi and internet"
      ;;
    refused) found+=". It doesn't get image $newest: that failed twice, or there'd be no way back to $image" ;;
    *) found+=", the newest there is" ;;
  esac
  found+=$(jq -r '.last // empty | ". The last update, from \(.from) to \(.to), ended like this: \(.ended)"' $router)
}

running() {
  [[ -e $home/trying ]] ||
    systemctl show -P ActiveState update-asked.timer update-asked.service update-install.service update-router.service | grep '^activ' > /dev/null
}

update() { # home or router, look or start
  local found unit="" away="" asked="" now=${NOW:-$(date +%H%M)}
  case $1 in home) look_home ;; router) look_router ;; *) echo "no: only home or router"; return ;; esac
  if running; then
    echo "an update is running, or starts in a moment. Before it: $found"
  elif [[ $2 != start ]]; then
    echo "$found.${unit:+ To have it now, start it. Then $away are away for a while.}"
  elif [[ -z $unit ]]; then
    echo "no: $found"
  # Reason: the home starts between 3 and 4:40 (update.nix) and the router at 5:15, and neither may cut off the other
  elif ((10#$now >= 230 && 10#$now < 600)); then
    echo "no: from 2:30 to 6 the night's own updates are running, or about to; ask again after 6"
  # Reason: later, so the agent still gets to say it. The name lets only one of them wait
  elif systemd-run --quiet --collect --unit=update-asked --on-active=120 --timer-property=AccuracySec=1s --setenv=PATH \
    /bin/sh -c "touch $asked; systemctl start $unit"; then
    echo "yes: it starts in 2 minutes. Then $away are away for a while. A chat message tells the owner when they're back, and how it went"
  fi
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
  propose) otium-backup propose "$first" "$second" && setup ;;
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
  update) update "$first" "$second" ;;
  *) echo "no: only status, now, propose, without-photos and update" ;;
esac || true # it said why
