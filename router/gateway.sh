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

# Reason: a fresh router lets root in without a key or password, a claimed one only with our key; this one call does both.
# A reset makes a new host key, so there's none to remember
on_router() {
  ssh -F /dev/null -i "$key" -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=5 \
    -o LogLevel=ERROR -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null "root@$gateway" "$@"
}
