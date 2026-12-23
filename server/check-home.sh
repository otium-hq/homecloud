# Checks one home's values file, otium-home.json: every field there, and its value usable.
# usage: otium-check-home FILE. Exit 0: good. Exit 1: one line per problem on stderr, never a secret's value.
# The order station runs it before boxing, the home server on first boot.
# Reason: -s reads the whole file as a list, so an empty file is caught too
problems=$(jq -rs --argjson reserved "$RESERVED" '
  def required: ["domain", "owner_name", "owner_login", "enrol_token", "router_ssh_key", "wifi_ssid",
                 "wifi_password", "time_zone"];
  # Reason: a home with a fixed address has no DNS to keep up to date
  def optional: ["ddns_password", "relay_config"];
  def multiline: ["router_ssh_key", "relay_config"];
  def check(name; ok; why): if has(name) and (.[name] | type == "string" and . != "" and (ok | not))
    then "\(name): \(why)" else empty end;
  if length != 1 or (.[0] | type != "object") then "the file is not one JSON object" else .[0] |
    (required - keys | .[] | "\(.): missing"),
    (keys - required - optional | .[] | "\(.): not a field we know"),
    (to_entries[] | select(.value | type != "string" or . == "") | "\(.key): must be text, and not empty"),
    # Reason: services read these from env files, where a line break would start a new variable
    (to_entries[] | select(.key as $k | multiline | index($k) | not)
      | select(.value | type == "string" and test("[[:cntrl:]]")) | "\(.key): has a line break or control character"),
    check("domain"; test("\\A([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\\.)+[a-z][a-z0-9-]{0,61}[a-z0-9]\\z");
      "not a domain name in lower case"),
    # Reason: every app takes this one name for good. Matrix keeps all-digit names for its guests
    check("owner_login"; test("\\A[a-z][a-z0-9]{0,31}\\z"); "needs 1 to 32 lowercase letters or digits, a letter first"),
    check("owner_login"; . as $login | $reserved | index($login) | not; "taken by the server or an agent; choose another"),
    # Reason: sign-up answers on the public address, so the token must hold 128 bits even in hex
    check("enrol_token"; test("\\A[A-Za-z0-9_-]{32,}\\z"); "needs 32 or more letters, digits, - or _"),
    check("wifi_ssid"; utf8bytelength <= 32; "longer than 32 bytes"),
    check("wifi_password"; test("\\A[ -~]{8,63}\\z"); "WPA takes 8 to 63 plain characters"),
    check("relay_config"; test("\\[Interface\\]") and test("PrivateKey") and test("\\[Peer\\]") and test("Endpoint");
      "not a WireGuard config")
  end' "$1" 2>/dev/null) || problems="the file is missing or is not valid JSON"

add() { problems+="${problems:+$'\n'}$1"; }
text() { jq -r "if type == \"object\" then .$1 // empty else empty end" "$2" 2>/dev/null || true; }

zone=$(text time_zone "$1")
if [[ -n $zone && ( ! $zone =~ ^[A-Z][A-Za-z_]+(/[A-Za-z0-9_+-]+)*$ || ! -f $ZONEINFO/$zone ) ]]; then
  add "time_zone: not an IANA time zone"
fi

key=$(mktemp)
trap 'rm -f "$key"' EXIT
text router_ssh_key "$1" > "$key"
if [[ -s $key ]] && ! ssh-keygen -y -P "" -f "$key" > /dev/null 2>&1; then
  add "router_ssh_key: not a private SSH key without a passphrase"
fi

if [[ -n $problems ]]; then
  echo "$problems" >&2
  exit 1
fi
