# Puts the newest published image on the router, at night. The old one goes along, and the router puts it back by itself unless
# this server says in time that the new one is good (files/etc/init.d/otium-update). So it also survives this server failing.
# Comes after gateway.sh. Reads IMAGES (claim.nix), PATIENCE, the seconds the router waits, and OUTSIDE, a page on the internet
tries=/var/lib/otium/router-update.json # {build: how often we tried it}

if [[ ! -e /run/otium/home.env ]]; then exit 0; fi # no home on this server yet (server/values.nix)
if ! find_router; then exit 0; fi

# The build it has, the newest there is, and both files. Everything the router says stays inside jq
plan=$(jq -r --argjson page "$page" '(.[$page.model] // {}) as $all | ($all | keys | max_by(tonumber)) as $next
  | select($next and ($next | tonumber) > $page.build)
  | [($page.build | tostring), $next, $all[$page.build | tostring] // "none", $all[$next]] | @tsv' "$IMAGES")
if [[ -z $plan ]]; then exit 0; fi
IFS=$'\t' read -r now next old new <<< "$plan"
if [[ $old == none ]]; then echo "no copy of its image $now, so no way back: the router keeps it" >&2; exit 1; fi

# Reason: twice, because the provider may be down just when the new image has to prove itself
[[ -s $tries ]] || echo '{}' > "$tries"
tried=$(jq --arg next "$next" '.[$next] // 0' "$tries")
if ((tried >= 2)); then exit 0; fi

jq -r .router_ssh_key "$home" > "$key"
# Reason: by name and through the router, because an address from the provider says nothing about a broken firewall or DNS
internet() { curl -sf --noproxy '*' --max-time 10 -o /dev/null "$OUTSIDE"; }
# Networks on the air, and seconds since its start
# shellcheck disable=SC2016 # the router fills this in
health() { on_router 'echo $(iw dev | grep -c "ssid ") $(cut -d. -f1 /proc/uptime)'; }
if ! internet; then echo "no internet now, so image $next couldn't prove itself: not tonight"; exit 0; fi
read -r wifi _ <<< "$(health)"

size=$(stat -c %s "$old")
on_router "rm -rf /etc/otium-update; sysupgrade -b /tmp/settings.tgz && mkdir -m 700 /etc/otium-update && mv /tmp/settings.tgz /etc/otium-update/ && cat > /etc/otium-update/old" < "$old"
on_router "cat > /tmp/new" < "$new"
# Reason: on most models the settings travel in the new system's own flash, packed and then unpacked. Too little room there,
# and OpenWrt goes on without them
if ! on_router "set -e
  echo '$(sha256sum < "$old" | cut -c1-64)  /etc/otium-update/old' | sha256sum -c > /dev/null
  echo '$(sha256sum < "$new" | cut -c1-64)  /tmp/new' | sha256sum -c > /dev/null
  [ \$(df -k /overlay | awk 'END { print \$4 }') -gt $((size / 1024 + 4096)) ] || { echo 'no room for the way back' >&2; exit 1; }
  echo $next > /etc/otium-update/build; echo $PATIENCE > /etc/otium-update/patience
  sysupgrade -T /tmp/new"; then
  on_router "rm -rf /etc/otium-update /tmp/new"
  exit 1
fi

jq --arg next "$next" '.[$next] += 1' "$tries" > "$tries.tmp" && mv "$tries.tmp" "$tries"
echo "image $now to $next, try $((tried + 1))"
SECONDS=0
on_router "sysupgrade /tmp/new" > /dev/null 2>&1 || true # the connection dies with the old system

# Not before half its time is up, so one that crashes after a few minutes isn't good yet. And not in the last seconds, when
# it may already be going back
online=""
while ((SECONDS < PATIENCE + 240)); do
  sleep 5
  if ! find_router; then continue; fi
  read -r wifi_now up <<< "$(health 2>/dev/null)" || true
  if [[ -z ${up:-} ]]; then continue; fi
  if [[ $(jq .build <<< "$page") != "$next" ]]; then
    if ((up < SECONDS)); then break; else continue; fi # started since, and it's the old one: it went back
  fi
  if ((wifi_now < wifi)) || ! internet; then continue; fi
  online=${online:-$SECONDS}
  if ((up > PATIENCE / 2 && up < PATIENCE - 15)) && on_router "rm -rf /etc/otium-update && sync"; then
    echo "image $next is good: Wi-Fi and internet were back after $online seconds"
    exit 0
  fi
done
echo "image $next didn't prove itself, so the router goes back to $now" >&2
exit 1
