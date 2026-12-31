# Shared by claim.sh and update.sh: is the router this server is plugged into one of ours?
# Reads LAN (interface name, a trailing + matches any ending)
home=/var/lib/otium/home.json
key=$RUNTIME_DIRECTORY/key # the caller writes it, once the router is known to be ours

# Sets gateway, interface and page, what the router says it is. Fails when it isn't one of ours
# Reason: anyone else's router must never see a sign-in from us, so ask it first what it is. This proves nothing: it only
# keeps us off routers that aren't ours
find_router() {
  gateway="" interface="" page=""
  local address device
  while read -r address device; do
    # shellcheck disable=SC2053,SC2034 # the pattern is meant to match, and only claim.sh reads interface
    if [[ $device == ${LAN/%+/*} ]]; then gateway=$address interface=$device; break; fi
  done < <(ip -4 -j route show default | jq -r '.[] | select(.gateway) | "\(.gateway) \(.dev)"')
  if [[ -z $gateway ]]; then return 1; fi
  page=$(curl -sf --noproxy '*' --max-time 5 --max-filesize 4096 "http://$gateway/otium-router.json" 2>/dev/null) || return 1
  jq -e '.name == "otium-router"' <<< "$page" > /dev/null 2>&1
}

updates=/var/lib/otium/router-update.json # {"tries": {build: how often}, "last": {"from", "to", "ended"}} (update.sh)
# Sets now, next, old and new: the image on the router, a newer one, and both files. Fails when there's nothing to put on
# Reason: two tries, because the provider may be down just when the new image has to prove itself
find_image() {
  [[ -s $updates ]] || echo '{}' > "$updates"
  local plan # everything the router says stays inside jq
  plan=$(jq -r --argjson page "$page" --slurpfile updates "$updates" '(.[$page.model] // {}) as $all | ($all | keys | max_by(tonumber)) as $next
    | select($next and ($next | tonumber) > $page.build and ($updates[0].tries[$next] // 0) < 2)
    | [($page.build | tostring), $next, $all[$page.build | tostring] // "none", $all[$next]] | @tsv' "$IMAGES")
  if [[ -z $plan ]]; then return 1; fi
  # shellcheck disable=SC2034 # claim.sh reads only old
  IFS=$'\t' read -r now next old new <<< "$plan"
}

# On a router with a new image. waiting: the old one is still there, for the way back. confirmed: update.sh took it away.
# lost: the settings didn't make it, and the old image travels with them
luggage() { on_router 'cd /etc/otium-update 2> /dev/null || { echo lost; exit; }; [ -s old ] && echo waiting || echo confirmed'; }

# ended HOW FROM TO: notes how an update went (update.sh)
ended() {
  jq --arg ended "$1" --argjson from "$2" --argjson to "$3" '.last = {$from, $to, $ended}' "$updates" > "$updates.tmp"
  mv "$updates.tmp" "$updates"
}

# Reason: a fresh router lets root in without a key or password, a claimed one only with our key; this one call does both.
# A reset makes a new host key, so there's none to remember
on_router() {
  ssh -F /dev/null -i "$key" -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=5 \
    -o LogLevel=ERROR -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null "root@$gateway" "$@"
}
