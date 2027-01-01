# otium-photo-repair   gives Immich again the work its queue lost: metadata first, then its pictures and videos. The queue
#                      lives in Redis: a power cut takes its last minutes, a restore all of it, and Immich's own nightly tasks
#                      redo only pictures, and only of photos whose metadata is there (immich-app/immich#32726). Needs Immich
#                      running.
umask 077
login=$(jq -r .owner_login /var/lib/otium/home.json)
password=/var/lib/otium/immich/$login
[[ -s $password ]] || exit 0 # no account in Immich yet, so no photos
api=http://127.0.0.1:$PORT/api
headers=$(mktemp)
# Reason: the password on stdin and the token in a file of our own, where no other user on the server can read them
jq -n --arg email "$login@$(jq -r .domain /var/lib/otium/home.json)" --rawfile password "$password" \
  '{email: ($email | ascii_downcase), password: ($password | rtrimstr("\n"))}' |
  curl -sS --fail --json @- $api/auth/login | jq -r '"Authorization: Bearer \(.accessToken)"' > "$headers"
call() { curl -sS --fail -H @"$headers" "$@"; }
# Reason: the sign-out is a courtesy, and the file with the token has to go either way
trap 'call -X POST $api/auth/logout > /dev/null || true; rm -f "${headers:?}"' EXIT

idle() { # until nothing in that queue waits or runs
  until call "$api/queues/$1" | jq -e '.statistics | .active + .waiting + .delayed == 0' > /dev/null; do sleep 10; done
}

# Reason: in this order, because Immich makes pictures and videos only of photos whose metadata it has. Without force it
# takes only those that lack them, and a video that needs no converted copy costs a look in the database. It refuses while
# that queue is busy, so an import that's still running goes first
for queue in metadataExtraction thumbnailGeneration videoConversion; do
  idle $queue
  call -X PUT --json '{"command": "start", "force": false}' "$api/jobs/$queue" > /dev/null
  idle $queue
done
