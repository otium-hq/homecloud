# Puts the newest published image on the router, at night. The old one goes along, and the router puts it back by itself unless
# this server says in time that the new one is good (files/etc/init.d/otium-update). So it also survives this server failing.
# Comes after gateway.sh. Reads IMAGES (claim.nix), PATIENCE, the seconds the router waits, and OUTSIDE, a page on the internet
# Leaves how it went in router-update.json, for whoever tells the owner. "ended" is one of:
#   updated, went back, no internet (nothing touched), not ready (nothing installed), settings lost (the new image runs, but as
#   a fresh router), trying (still running; if this server goes off meanwhile, claim.sh finds out the end), unclear (not
#   confirmed, not seen going back)
saved=/var/lib/otium/router-settings.tgz # the router's settings from right before the last flashing

if [[ ! -e /run/otium/home.env ]]; then exit 0; fi # no home on this server yet (server/values.nix)
if ! find_router || ! find_image; then exit 0; fi

if [[ $old == none ]]; then ended "not ready" "$now" "$next"; echo "no copy of its image $now, so no way back: the router keeps it" >&2; exit 1; fi

jq -r .router_ssh_key "$home" > "$key"
# Reason: by name and through the router, because an address from the provider says nothing about a broken firewall or DNS
internet() { curl -sf --noproxy '*' --max-time 10 -o /dev/null "$OUTSIDE"; }
# Networks on the air, and seconds since its start
# shellcheck disable=SC2016 # the router fills this in
health() { on_router 'echo $(iw dev | grep -c "ssid ") $(cut -d. -f1 /proc/uptime)'; }
if ! internet; then ended "no internet" "$now" "$next"; echo "no internet now, so image $next couldn't prove itself: not tonight"; exit 0; fi
read -r wifi _ <<< "$(health)" || true
# Reason: bash counts an empty one as 0, and then an image without Wi-Fi would do
if [[ -z $wifi ]]; then ended "not ready" "$now" "$next"; echo "the router didn't say how its Wi-Fi is, so image $next has to wait" >&2; exit 1; fi

# Every way out before the router starts writing leaves the router as it was. A full flash would keep the owner from saving anything
# shellcheck disable=SC2329 # trap calls it
undo() {
  rm -f "$saved.tmp"
  on_router "rm -rf /etc/otium-update /tmp/new /tmp/settings.tgz" || true
  ended "not ready" "$now" "$next"
  echo "image $next isn't on, the router stays as it was" >&2
}
trap undo EXIT
size=$(stat -c %s "$old")
# Reason: twice the old image, because on most models the settings travel in the new system's own flash, packed and then
# unpacked. Too little room there, and OpenWrt goes on without them
on_router "rm -rf /etc/otium-update
  [ \$(df -k /overlay | awk 'END { print \$4 }') -gt $((2 * size / 1024 + 4096)) ] || { echo 'no room for the way back' >&2; exit 1; }
  sysupgrade -b /tmp/settings.tgz && cat /tmp/settings.tgz" > "$saved.tmp"
mv "$saved.tmp" "$saved"
on_router "mkdir -m 700 /etc/otium-update && mv /tmp/settings.tgz /etc/otium-update/ && cat > /etc/otium-update/old" < "$old"
on_router "cat > /tmp/new" < "$new"
on_router "set -e
  echo '$(sha256sum < "$old" | cut -c1-64)  /etc/otium-update/old' | sha256sum -c > /dev/null
  echo '$(sha256sum < "$new" | cut -c1-64)  /tmp/new' | sha256sum -c > /dev/null
  echo $next > /etc/otium-update/build; echo $PATIENCE > /etc/otium-update/patience
  sysupgrade -T /tmp/new"
trap - EXIT

jq --arg next "$next" '.tries[$next] += 1' "$updates" > "$updates.tmp" && mv "$updates.tmp" "$updates"
ended "trying" "$now" "$next"
echo "image $now to $next, try $(jq --arg next "$next" '.tries[$next]' "$updates")"
# Its exit code says nothing: the connection dies with the old system, in more than one way
on_router "sysupgrade /tmp/new" > /dev/null 2>&1 || true
SECONDS=0 # from here on, because a slow router needs a while to pack its settings

# Not before half its time is up, so one that crashes after a few minutes isn't good yet. And not in the last seconds, when
# it may already be going back
online="" result=unclear
while ((SECONDS < PATIENCE + 240)); do
  sleep 5
  if ! find_router; then continue; fi
  read -r wifi_now up <<< "$(health 2>/dev/null)" || true
  if [[ -z ${up:-} ]]; then continue; fi
  if [[ $(jq .build <<< "$page") != "$next" ]]; then
    if ((up < SECONDS)); then result="went back"; break; fi # started since, and it's the old one
    # Reason: before writing, the router stops everything, its web page too. So still answering after a minute, with no
    # sysupgrade at work that may yet want the image, it has refused
    if ((SECONDS > 60)) && [[ $(on_router 'pgrep upgrade > /dev/null && echo busy || echo idle') == idle ]]; then undo; exit 1; fi
    continue
  fi
  case $(luggage 2>/dev/null) in
    # Reason: then claim.sh sets it up like a fresh one, which looks good, but what the owner changed on it is gone
    lost) result="settings lost"; break ;;
    confirmed) result=updated; break ;; # by us, one round ago, and only the answer got lost
    waiting) ;;
    *) continue ;;
  esac
  if ((wifi_now < wifi)) || ! internet; then continue; fi
  online=${online:-$SECONDS}
  # The folder stays, so nobody takes a confirmed image for lost settings
  if ((up > PATIENCE / 2 && up < PATIENCE - 15)) && on_router "cd /etc/otium-update && rm -f old settings.tgz && sync"; then
    result=updated; break
  fi
done
ended "$result" "$now" "$next"
case $result in
  updated) echo "image $next is good: Wi-Fi and internet were back after $online seconds"; exit 0 ;;
  "went back") echo "image $next didn't prove itself, the router is back on $now" ;;
  "settings lost") echo "image $next is on, but the router forgot what the owner changed on it: it's set up like new, with the label's Wi-Fi. The old settings are in $saved" ;;
  *) echo "image $next didn't prove itself, and the router wasn't seen going back to $now" ;;
esac >&2
exit 1
