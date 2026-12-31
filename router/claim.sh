# Sets up the router this server is plugged into, if it's one of ours. Runs every few minutes (claim.nix).
# Reads LAN (interface name, a trailing + matches any ending), ZONES (tzdata's zone.tab) and SETTINGS (settings.sh)
home=/var/lib/otium/home.json
password=/var/lib/otium/router-password
answer=/run/otium/router.json # for the page beside the power button: {"internet": "public" | "private" | "shared" | "none"}
# Reason: the page takes the file as true, so it only stays when this run ends with a fresh one
fresh=""
trap '[[ -n $fresh ]] || rm -f "$answer" "$answer.tmp"' EXIT

if [[ ! -e /run/otium/home.env ]]; then exit 0; fi # no home on this server yet (server/values.nix)

gateway="" interface=""
while read -r address device; do
  # shellcheck disable=SC2053 # the pattern is meant to match
  if [[ $device == ${LAN/%+/*} ]]; then gateway=$address interface=$device; break; fi
done < <(ip -4 -j route show default | jq -r '.[] | select(.gateway) | "\(.gateway) \(.dev)"')
if [[ -z $gateway ]]; then exit 0; fi

# Reason: anyone else's router must never see a sign-in from us, so ask it first what it is. This proves nothing: it only
# keeps us off routers that aren't ours
if ! curl -sf --noproxy '*' --max-time 5 --max-filesize 4096 "http://$gateway/otium-router.json" 2>/dev/null \
  | jq -e '.name == "otium-router"' > /dev/null 2>&1; then exit 0; fi

key=$RUNTIME_DIRECTORY/key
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

# Reason: a fresh router lets root in without a key or password, a claimed one only with our key; this one call does both.
# A reset makes a new host key, so there's none to remember
if ! said=$(settings | ssh -F /dev/null -i "$key" -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=10 \
  -o LogLevel=ERROR -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null "root@$gateway" sh -s); then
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
jq -nc --arg internet "$internet" '{$internet}' > "$answer.tmp"
chmod 644 "$answer.tmp"
mv "$answer.tmp" "$answer"
fresh=1
