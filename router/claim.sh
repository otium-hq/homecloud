# Sets up the router this server is plugged into, if it's one of ours. Runs every few minutes (claim.nix).
# Comes after gateway.sh. Reads ZONES (tzdata's zone.tab) and SETTINGS (settings.sh)
password=/var/lib/otium/router-password
# For the page beside the power button, and the agents: {"internet": "public" | "private" | "shared" | "none", "image": the build
# it has, "newest": the newest there is for it, "update": whether update.sh would put that on}
answer=/run/otium/router.json
# Reason: the page takes the file as true, so it only stays when this run ends with a fresh one
fresh=""
trap '[[ -n $fresh ]] || rm -f "$answer" "$answer.tmp"' EXIT

if [[ ! -e /run/otium/home.env ]]; then exit 0; fi # no home on this server yet (server/values.nix)

if ! find_router; then exit 0; fi
jq -r .router_ssh_key "$home" > "$key"
# Reason: on a line of its own, so an unusable key stops us here. Without a key on it, a claimed router would lock us out
public=$(ssh-keygen -y -f "$key")

# The router's own password: nobody needs it day to day.
# Once the vault is in the home, it goes in there as one more login. Never the home's password: LuCI answers over plain http
if [[ ! -s $password ]]; then
  openssl rand -hex 16 > "$password.tmp"
  mv "$password.tmp" "$password"
fi

zone=$(jq -r .time_zone "$home")
country=$(awk -F '\t' -v zone="$zone" '$3 == zone { print $1 }' "$ZONES") # empty for a zone without one, like Etc/UTC
server=$(ip -4 -j route get "$gateway" | jq -r '.[0].prefsrc')

# Reason: over stdin, so no secret shows up in a process list. @sh quotes them for the router's shell
settings() {
  jq -r --arg key "$public" --arg password "$(< "$password")" --arg country "$country" \
    --arg ip "$server" --arg mac "$(< "/sys/class/net/$interface/address")" \
    '@sh "KEY=\($key) PASSWORD=\($password) COUNTRY=\($country) SERVER_IP=\($ip) SERVER_MAC=\($mac) SSID=\(.wifi_ssid) WIFI_PASSWORD=\(.wifi_password)"' "$home"
  cat "$SETTINGS"
}

if ! said=$(settings | on_router sh -s); then
  echo "the router at $gateway is an OTIUM router but couldn't be set up. If it belonged to another home, reset it" >&2
  exit 1
fi
grep -v '^wan=' <<< "$said" || true

# private: usually another router is in front. shared: the provider gives several customers one address (100.64.0.0/10)
case $(sed -n 's/^wan=//p' <<< "$said") in
  "") internet=none ;;
  10.* | 192.168.* | 172.1[6-9].* | 172.2[0-9].* | 172.3[01].*) internet=private ;;
  100.6[4-9].* | 100.[7-9][0-9].* | 100.1[01][0-9].* | 100.12[0-7].*) internet=shared ;;
  *) internet=public ;;
esac
if find_image && [[ $old != none ]]; then update=true; else update=false; fi
jq -c --arg internet "$internet" --argjson page "$page" --argjson update "$update" \
  '{$internet, image: $page.build, newest: ([$page.build, (.[$page.model] // {} | keys[] | tonumber)] | max), $update}' "$IMAGES" > "$answer.tmp"
chmod 644 "$answer.tmp"
mv "$answer.tmp" "$answer"
fresh=1

# An update that nobody saw the end of, because this server went off meanwhile. /run/otium-update-router is there while one runs
read -r how from to <<< "$(jq -r '.last // {} | "\(.ended) \(.from) \(.to)"' "$updates")"
if [[ $how == trying && ! -e /run/otium-update-router ]]; then
  case $(jq .build <<< "$page") in
    "$from") ended "went back" "$from" "$to" ;;
    "$to") case $(luggage) in
      confirmed) ended updated "$from" "$to" ;;
      lost) ended "settings lost" "$from" "$to" ;;
      *) ;; # still waiting for a word that won't come, so it goes back soon
    esac ;;
    *) ended unclear "$from" "$to" ;;
  esac
fi
