# Every reason our scripts can give the owner has its Spanish in server/spanish.sh. Run it in the repo's folder.
set -euo pipefail
. server/spanish.sh
reasons=$(
  grep -ohE '(why|reason)="[^"$]+"' server/update.sh server/backup-watch.sh | cut -d'"' -f2
  sed -n '/^why() {/,/^}/p' server/backup-why.sh | grep -oE 'echo "[^"$]+"' | cut -d'"' -f2
  grep -ohE '(no|echo) "[^"$]+"( >&2|$)' server/backup.sh server/backup-drive.sh | cut -d'"' -f2 | sed -E 's/^(yes|no): //' | grep -v '^Now \|^One of'
  grep -oE 'echo "[^"$]+" > \$dir/problem' server/backup.sh | cut -d'"' -f2
)
[[ $(wc -l <<< "$reasons") -ge 15 ]] # or the scripts changed and this finds nothing
while read -r reason; do
  [[ $(in_spanish "$reason") != "$reason" ]] || { echo "no Spanish for: $reason"; exit 1; }
done <<< "$reasons"
