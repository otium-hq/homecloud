# otium-backup use s3 ENDPOINT BUCKET    back up to an S3-style service from now on; its key id and secret on stdin, a line each
# otium-backup use drive                 back up to the USB drive that's plugged in, whenever it is
# otium-backup accept                    say yes to the place an agent proposed, and type its key; for a server without the page
# otium-backup now                       back up now, and wait for it
# otium-backup status                    when it last worked, or what's wrong
# otium-backup sheet                     print the recovery sheet: whoever has it can read the backup
# otium-backup restore                   on a server with no home yet: bring one back, its sheet on stdin
# Answers start with "yes:" or "no:". The sheet is the env file that the backup itself runs on, so plain restic can read
# a backup with it too, without this server or us.
umask 077
dir=/var/lib/otium-backup
sheet=$dir/sheet
drive=/run/otium-drive
log=$(mktemp)
mounted=
# Reason: only when we mounted it, or asking for the status would take the drive from a running backup
trap 'rm -f "$log"; release' EXIT
mkdir -p $dir

no() { echo "no: $1" >&2; exit 1; }

# Reason: a double click would make two passwords, and the sheet could end up with the wrong one
alone() { exec 8> /run/otium-backup.lock; flock --nonblock 8 || no "it's being set up right now"; }

load() { # a sheet
  # Reason: a person may have typed it, so take the lines we know and never run it
  while read -r line || [[ -n $line ]]; do # the last line may have no end
    line=$(tr -d ' \r' <<< "$line")
    key=${line%%=*} value=${line#*=}
    case $key in
      RESTIC_REPOSITORY | RESTIC_PASSWORD | AWS_ACCESS_KEY_ID | AWS_SECRET_ACCESS_KEY)
        [[ $value =~ ^[A-Za-z0-9/+=_.:-]+$ ]] || no "$key has a character it can't have"
        export "$key=$value"
        ;;
    esac
  done < "$1"
  [[ -n ${RESTIC_REPOSITORY:-} && -n ${RESTIC_PASSWORD:-} ]] || no "the sheet needs RESTIC_REPOSITORY and RESTIC_PASSWORD"
  if [[ $RESTIC_REPOSITORY == "$drive"* ]]; then
    systemctl stop --no-warn restic-backups-home.service # it may be using the drive; it carries on at its next run
    otium-backup-drive attach "${@:2}" 2> "$log" || no "$(cat "$log")"
    mounted=1
  fi
}

# Reason: restic keeps trying a server that doesn't answer for minutes; a person is waiting
quick() { timeout 90 restic "$@" 2>> "$log"; }

try() { # write a file there, read it back, delete it
  # Reason: init says at once what's wrong, where reading keeps retrying. It makes the bucket too, if the key may
  quick init > /dev/null || { grep -q "already" "$log" && quick cat config > /dev/null; } || return 1
  local id
  id=$(echo works | quick backup --stdin --stdin-filename otium-test --json | jq -r 'select(.snapshot_id) | .snapshot_id') &&
    [[ $(quick dump "$id" otium-test) == works ]] && quick forget "$id" > /dev/null
}

release() { [[ -z $mounted ]] || otium-backup-drive detach; mounted=; }

use() { # new for a drive that may hold no backup yet, then the sheet's lines without the password
  # Reason: one password for good, so a sheet printed for an old destination still opens it
  local password
  alone
  password=$(sed -n s/^RESTIC_PASSWORD=//p $sheet 2>/dev/null) || password=$(openssl rand -hex 16)
  printf '%s\n' "${@:2}" "RESTIC_PASSWORD=$password" > $sheet.new
  load $sheet.new "$1"
  # Reason: the old destination stays until the new one has proved itself
  try || no "$(why)"
  release
  sync $sheet.new
  # Reason: a backup that still runs to the old place would end as a good one of the new place, which is empty.
  # --no-warn, because the page shows whatever comes before the "yes:"
  systemctl stop --no-warn restic-backups-home.service photo-backup.service
  mv $sheet.new $sheet
  rm -f "${dir:?}"/{last-good,problem,warned,damaged,damage-told,read-back,proposal,photos-{good,problem,warned,most,left,read-back}}
  # Reason: an owner who keeps the originals waits to hear that all photos are there, and at the new place none are yet
  if [[ -e $dir/photos-told ]]; then touch $dir/photos-behind; else rm -f $dir/photos-behind; fi
  systemctl start --no-block restic-backups-home.service
  echo "yes: it can write there and read it back. The first backup is running."
}

case "${1:-} ${2:-}" in
  "use s3")
    { read -r id && read -r secret; } || no "it needs a key id and a secret, a line each"
    url=$3
    [[ $url =~ ^(https?://)?[A-Za-z0-9.-]+(:[0-9]+)?/?$ ]] || no "that isn't an address of a storage service"
    [[ $4 =~ ^[A-Za-z0-9.-]+$ ]] || no "that isn't a bucket's name"
    url=${url%/}
    [[ $url == http*://* ]] || url=https://$url
    use "" "RESTIC_REPOSITORY=s3:$url/$4" "AWS_ACCESS_KEY_ID=$id" "AWS_SECRET_ACCESS_KEY=$secret"
    ;;
  "propose "*) # an agent's idea; the owner says yes on the page or with accept, and types the key there
    # Reason: no address inside the home, or a tricked agent could have the owner's yes knock on its doors
    [[ ${2,,} =~ ^(https://)?([a-z0-9-]+\.)+[a-z]{2,}$ && ! ${2,,} =~ \.(local|localdomain|lan|internal|home|arpa)$ ]] \
      || no "that isn't a public address of a storage service"
    [[ ${3:-} =~ ^[A-Za-z0-9.-]+$ ]] || no "that isn't a bucket's name"
    printf '%s\n' "${2#https://}" "$3" > $dir/proposal.new
    mv $dir/proposal.new $dir/proposal
    echo "yes: proposed. The owner has a day to agree."
    ;;
  "accept ")
    mapfile -t plan < <("$0" plan)
    [[ -n ${plan[2]:-} ]] || no "no agent has suggested a place in the last day"
    [[ -z ${plan[0]} ]] || echo "Now your backup goes to ${plan[0]}. A new one starts at the new place, and the old one stays where it is."
    echo "One of your agents suggests https://${plan[1]}/${plan[2]}."
    read -rp "Is that your own account? yes or no: " answer
    [[ $answer == yes ]] || no "nothing changed"
    read -rp "Key ID: " id
    read -rsp "Secret key (you won't see it as you type): " secret
    echo
    # Reason: a pasted key often brings a space along
    "$0" use s3 "${plan[1]}" "${plan[2]}" <<< "${id//[[:space:]]/}"$'\n'"${secret//[[:space:]]/}" || exit
    printf '\nThis is your recovery sheet. Print it and keep it somewhere else than your home. Anyone who has it can read your backup; without it nobody can open the backup, not even us.\n\n'
    "$0" sheet
    ;;
  "plan ") # for the page and accept: where the backup is now, then the proposed address and bucket
    sed -n s/^RESTIC_REPOSITORY=//p $sheet 2>/dev/null || echo
    [[ -z $(find $dir/proposal -mmin -1440 2>/dev/null) ]] || cat $dir/proposal
    ;;
  "use drive") use new "RESTIC_REPOSITORY=$drive/otium-backup" ;;
  "now " | "status ")
    [[ $1 == status || ! -e $sheet ]] || systemctl start restic-backups-home.service || true # the answer is below
    if [[ -e $dir/restoring ]]; then
      [[ $(systemctl show -P SubState otium-restore) != auto-restart ]] || no "the home is coming back; it stopped halfway and tries again by itself. Reason: $(cat $dir/problem)"
      no "the home is coming back. This can take hours."
    fi
    [[ -e $sheet ]] || no "no backup is set up. If this drive dies, everything is gone."
    problem=$(cat $dir/problem 2>/dev/null) || true
    # Reason: a backup that works doesn't repair what's damaged there. Only a new place does
    [[ ! -e $dir/damaged ]] || problem=${problem:-part of the backup is damaged}
    [[ -z $problem ]] || no "$problem. Last backed up: $(date -r $dir/last-good '+%F %H:%M' 2>/dev/null || echo never)"
    [[ -e $dir/last-good ]] || no "nothing is backed up yet$(photos)"
    echo "yes: last backed up $(date -r $dir/last-good '+%F %H:%M')$(photos)"
    ;;
  "sheet ")
    [[ -e $sheet ]] || no "no backup is set up"
    cat $sheet
    ;;
  "restore ")
    alone
    # Reason: one that's already coming back uses the same drive and folder. It goes on afterwards, with the new sheet if that opens
    systemctl stop otium-restore.service
    trap 'rm -f "$log"; release; [[ ! -e $dir/restoring ]] || systemctl start --no-block otium-restore.service' EXIT
    [[ ! -e /var/lib/otium/home.json && ! -e /boot/otium-home.json ]] || no "this server already has a home"
    cat > $dir/restoring.new
    load $dir/restoring.new
    # Reason: no lock, because the old server may have died while it held one
    versions=$(quick dump --no-lock --path /var/lib/otium-copy latest /var/lib/otium-copy/versions.json) || no "$(why)"
    # Reason: an app can't read data from a newer version of itself
    newer=$(jq -r 'to_entries[] | "\(.key) \(.value)"' <<< "$versions" | while read -r app version; do
      ours=$(jq -r --arg app "$app" '.[$app] // "0"' "$VERSIONS")
      [[ $(printf '%s\n' "$ours" "$version" | sort -V | tail -n 1) == "$ours" ]] || echo "$app"
    done)
    [[ -z $newer ]] || no "the backup is from a newer release than this server; update the server first"
    release
    # Reason: systemd reads it next, so it gets the cleaned values, not what was typed
    for key in RESTIC_REPOSITORY RESTIC_PASSWORD AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY; do
      [[ -z ${!key:-} ]] || echo "$key=${!key}"
    done > $dir/restoring.new
    sync $dir/restoring.new
    # Reason: what another sheet already brought is from another home
    [[ $(cat $dir/restoring 2>/dev/null) == "$(cat $dir/restoring.new)" ]] || rm -rf /var/lib/otium-restore
    rm -f $dir/{problem,damaged}
    mv $dir/restoring.new $dir/restoring
    echo "yes: the home is coming back; otium-backup status says when it's done"
    ;;
  # The backup's own unit calls these three (backup.nix): before it starts, when everything worked, and always at the end
  "mine ") # unless the home was restored onto another server since; two of them would delete each other's copies
    owner=$(restic snapshots --no-lock --tag otium-moved --json | jq -r 'max_by(.time).hostname // empty')
    [[ -z $owner || $owner == $(cat /etc/machine-id) ]] || no "this home lives on another server now"
    ;;
  "worked ")
    if [[ -s /var/lib/otium-copy/failed ]]; then
      echo "it couldn't copy: $(cat /var/lib/otium-copy/failed)" > $dir/problem
    else
      rm -f $dir/problem
      touch $dir/last-good
    fi
    # Once a week, read some of it back, so damage shows up before the day it's needed
    [[ -z $(find $dir/read-back -mtime -7 2>/dev/null) ]] || exit 0
    if restic check --read-data-subset=500M > "$log" 2>&1; then
      touch $dir/read-back
    else
      cat "$log" >&2
      why > $dir/problem # notes damage too
    fi
    ;;
  "ended ")
    if otium-backup-drive gone; then
      echo "its drive was unplugged halfway" > $dir/problem
    elif [[ $SERVICE_RESULT != success && $SERVICE_RESULT != exec-condition ]]; then # that's a drive that's away, which is fine
      journalctl --sync
      journalctl "_SYSTEMD_INVOCATION_ID=$INVOCATION_ID" -o cat > "$log"
      why > $dir/problem
    fi
    ;;
  *) sed -n 's/^# \(otium-backup\)/\1/p' "$0" >&2; exit 2 ;;
esac
