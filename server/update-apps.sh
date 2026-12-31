# otium-update-apps NAME...    wait until each of these works, $PATIENCE seconds at most. Exit 1 if one still doesn't; those
#                              are in /var/lib/otium-update/waiting-for, one per line. update.sh has the names. Needs DOMAIN.
waiting=/var/lib/otium-update/waiting-for
login=$(jq -r .owner_login /var/lib/otium/home.json)

get() { curl -sS --fail -o /dev/null --max-time 10 "$@"; }
# Reason: from a file, never as an argument, which any process on the server can read
password() { echo "user = \"$1:$(cat "/var/lib/otium/$2")\""; }

# Reason: every check has its own limit, so an app that hangs can't use up the others' time
works() {
  case $1 in
    # Reason: the owner's name comes from its database, and without a sign-in, because Synapse takes only a few
    chat) get "$CHAT/_matrix/client/v3/profile/@$login:$DOMAIN" ;;
    documents) get -H @<(echo "Authorization: Token $(cat "/var/lib/otium/paperless/$login.token")") "$DOCUMENTS/api/documents/?page_size=1" ;;
    health) get -H @<(echo "Authorization: Token $(cat "/var/lib/otium/wger/$login.token")") "$HEALTH/api/v2/weightentry/?limit=1" ;;
    calendar) get -K <(password "$login" "radicale/$login") -X PROPFIND -H "Depth: 0" "$CALENDAR/$login/" ;;
    # Reason: Immich asks its database whether the owner's account is there, so this needs no sign-in
    photos) [[ $(curl -sS --fail --max-time 10 "$PHOTOS/api/server/config" | jq .isInitialized) == true ]] ;;
    vault) get "$VAULT/alive" ;; # it asks its database
    notifications) get -K <(password phone ntfy-phone-password) "$NOTIFICATIONS/upcheck/auth" ;;
    agents) get "$AGENTS/readyz" ;;

    database) pg_isready -q -h /run/postgresql ;;
    # Reason: an address from the home's router, whether or not the internet is there
    network) ip -4 -o address show scope global | grep -v ' docker0 ' > /dev/null ;;
    # Reason: sign-up has to look in its database before it can say no to a code that never existed
    sign-up)
      never=$(printf '0%.0s' {1..64})
      [[ $(curl -sS -o /dev/null --max-time 10 -w '%{http_code}' --json "{\"token\": \"$never\", \"phone_key\": \"$never\"}" "$SIGN_UP/enrol") == 403 ]]
      ;;
    # Reason: a release that can't read our release file would be this home's last one
    updates)
      systemctl is-active --quiet update-download.timer && systemctl is-active --quiet update-install.timer &&
        [[ -n $(otium-update-choice /var/lib/otium-update/release.json "$TRUSTED" $((RELEASE - 1)) 0) ]]
      ;;
    *) echo "$1 isn't in this release" ;; # the list comes from the release before
  esac
}

pending=("$@")
while true; do
  left=()
  for one in "${pending[@]}"; do works "$one" || left+=("$one"); done
  pending=("${left[@]}")
  (IFS=$'\n'; echo "${pending[*]}") > $waiting
  [[ ${#pending[@]} -gt 0 ]] || break
  [[ $SECONDS -lt $PATIENCE ]] || exit 1
  sleep 5
done
rm $waiting
