# Runs on the router, as root, after the lines claim.sh puts in front: KEY PASSWORD COUNTRY SERVER_IP SERVER_MAC SSID WIFI_PASSWORD
set -eu
changed=""
want() { [ "$(uci -q get "$1")" = "$2" ] || { uci set "$1=$2"; changed=1; }; }

# Reason: a function, called at the very end, so nothing runs before all of it has arrived
main() {
  # Reason: a run that was cut off leaves values that look right but were never put to use. Only ours: the owner may be busy too
  for ours in dhcp.otium_server firewall.otium_80 firewall.otium_443; do uci -q revert $ours || true; done

  # Every time: the server keeps its address, and the internet reaches it on 80 and 443. Nothing else is ever forwarded
  want dhcp.otium_server host
  want dhcp.otium_server.mac "$SERVER_MAC"
  want dhcp.otium_server.ip "$SERVER_IP"
  for port in 80 443; do
    want firewall.otium_$port redirect
    want firewall.otium_$port.name "home server $port"
    want firewall.otium_$port.target DNAT
    want firewall.otium_$port.src wan
    want firewall.otium_$port.dest lan
    want firewall.otium_$port.proto tcp
    want firewall.otium_$port.src_dport $port
    want firewall.otium_$port.dest_ip "$SERVER_IP"
    want firewall.otium_$port.dest_port $port
  done
  if [ -n "$changed" ]; then
    # A reload takes uncommitted values too. Committed last, so a run that stops before this does it all again
    /etc/init.d/dnsmasq reload
    /etc/init.d/firewall reload
    uci commit dhcp
    uci commit firewall
    echo "forwards 80 and 443 to $SERVER_IP"
  fi

  # The address the internet side got, empty for none
  wan=$(ubus call network.interface.wan status | jsonfilter -e '@["ipv4-address"][0].address') || true
  echo "wan=$wan"

  # Once per router: a Wi-Fi name or password the owner changes later stays
  [ -z "$(uci -q get system.@system[0].otium_claimed)" ] || exit 0

  radios=$(uci -q show wireless | sed -n "s/^wireless\.\([^.=]*\)=wifi-device$/\1/p")
  [ -n "$radios" ] || { echo "its radios aren't up yet" >&2; exit 1; }

  # Our key first, then the open door shut, and only then Wi-Fi
  umask 077
  grep -qsxF "$KEY" /etc/dropbear/authorized_keys || echo "$KEY" > /etc/dropbear/authorized_keys
  sync # Reason: after a power cut, a password without our key would lock us out
  printf '%s\n%s\n' "$PASSWORD" "$PASSWORD" | passwd root > /dev/null 2>&1
  uci set dropbear.@dropbear[0].PasswordAuth=off
  uci set dropbear.@dropbear[0].RootPasswordAuth=off
  uci commit dropbear
  /etc/init.d/dropbear reload

  for radio in $radios; do
    encryption=sae-mixed # WPA3, and WPA2 for older devices
    disabled=0
    if [ "$(uci -q get wireless.$radio.band)" = 6g ]; then
      encryption=sae # 6 GHz allows nothing older
      [ -n "$COUNTRY" ] || disabled=1 # and needs to know the country
    fi
    [ -z "$COUNTRY" ] || uci set wireless.$radio.country="$COUNTRY"
    uci set wireless.default_$radio.ssid="$SSID"
    uci set wireless.default_$radio.encryption=$encryption
    uci set wireless.default_$radio.key="$WIFI_PASSWORD"
    uci set wireless.default_$radio.disabled=$disabled
  done
  uci commit wireless
  wifi reload

  # Reason: last, so a power cut halfway means the next run does it all again
  uci set system.@system[0].otium_claimed=1
  uci commit system
  sync
  echo "claimed"
}
main
