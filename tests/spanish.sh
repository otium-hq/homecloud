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

# A sign-out that fails names its apps: in the chat from server/spanish.sh, on sign-up's pages from signup/store.py
apps=$(grep -oE 'sign_out (\\"[^"]+\\"|[a-z]+) [a-z]+_' server/sign-out.nix | sed -E 's/^sign_out (.*) [a-z]+_$/\1/; s/\\"//g')
[[ $(wc -l <<< "$apps") -ge 7 ]] # or sign-out.nix changed and this finds nothing
while read -r app; do
  [[ $app == chat || $(in_spanish "$app") != "$app" ]] || { echo "no Spanish in the chat for: $app"; exit 1; }
  grep -qF "\"$app\": \"" signup/store.py || { echo "no Spanish on sign-up's pages for: $app"; exit 1; }
done <<< "$apps"
