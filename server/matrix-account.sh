# otium-matrix-account create LOGIN NAME     make the account if it's missing, and give it its password again if somebody
#                                            changed it in an app; signs nobody out, safe to run at every boot
# otium-matrix-account picture LOGIN PNG     its picture, if it doesn't have this one yet
# otium-matrix-account new-password LOGIN    a new password, which signs out every device but the home's own for them; safe to
#                                            repeat after a failure
# otium-matrix-account keys LOGIN            a person's encryption keys, locked with their password, and the home's own device for
#                                            them, which keeps what's written while they have no phone. Keys they locked with
#                                            something of their own stay as they are, without that device, and the home says so once
# otium-matrix-account own-keys LOGIN        the same for an account that's the home's own, which starts over if nothing opens them
# otium-matrix-account chat LOGIN OWNER      an open chat between the two, once; the owner has nothing to accept. LOGIN otium
#                                            is "Your home", where only the home writes
# otium-matrix-account encrypt LOGIN         turns on encryption in that open chat, for good
# otium-matrix-account notice LOGIN ID ENGLISH SPANISH  a message there, once per ID, in the owner's language
# otium-matrix-account say LOGIN             writes stdin in that open chat
# otium-matrix-account devices LOGIN         how many apps this account is signed in on, without the home's own
# otium-matrix-account messages LOGIN        0 while that open chat is empty, 1 when somebody has written there
# The password is in /var/lib/otium/matrix/LOGIN. Needs DOMAIN, and Synapse running.
umask 077
command=$1 login=$2
api=http://127.0.0.1:$PORT
passwords=/var/lib/otium/matrix
devices=/var/lib/otium-chat # the home's own devices, a folder of keys for each
user="@$login:$DOMAIN"
mkdir -p $passwords

curl() { command curl --max-time 60 "$@"; } # a Synapse that hangs must not stop whoever waits for this

save_password() { # file
  [[ -s $1 ]] && return
  openssl rand -hex 32 > "$1.tmp"
  sync "$1.tmp"
  mv "$1.tmp" "$1"
}

# Secrets go through stdin and files, never through arguments, which any process on the server can read
call() { # method path; the body on stdin
  curl -sS --fail-with-body -X "$1" -H @"$auth" --json @- "$api$2"
}

# Synapse's admin API needs an admin; this one is the server's own, used only here
admin=otium-server
auth=$passwords/$admin.auth
# Reason: one sign-in, kept. Synapse takes only a few, and while an app is broken we're here again and again
if ! curl -sS --fail -o /dev/null -H @"$auth" $api/_matrix/client/v3/account/whoami 2> /dev/null; then
  save_password $passwords/$admin
  docker exec -i synapse sh -c "read -r p; register_new_matrix_user --exists-ok --admin -u $admin -p \"\$p\" \
    -c /config/homeserver.yaml http://localhost:8008" < $passwords/$admin > /dev/null
  jq -R --arg user $admin '{ type: "m.login.password", identifier: { type: "m.id.user", user: $user }, password: . }' $passwords/$admin \
    | curl -sS --fail-with-body --json @- $api/_matrix/client/v3/login | jq -r '"Authorization: Bearer \(.access_token)"' > "$auth.tmp"
  sync "$auth.tmp"
  mv "$auth.tmp" "$auth"
fi

# Acts as someone, for five minutes and without a new device on their list
as() { # user, method, path; the body on stdin
  local token
  token=$(jq -n '{ valid_until_ms: ((now + 300) * 1000 | floor) }' | call POST "/_synapse/admin/v1/users/$1/login" | jq -r .access_token)
  curl -sS --fail-with-body -X "$2" -H @<(echo "Authorization: Bearer $token") --json @- "$api/_matrix/client/v3/$3"
}

# Back in the room if they left it
bring_in() { # person, room, who's always in it
  if echo | call GET "/_synapse/admin/v1/rooms/$2/members" | jq -e --arg person "$1" '.members | index($person)' > /dev/null; then return; fi
  if echo '{}' | as "$1" POST "join/$2" > /dev/null 2>&1; then return; fi
  jq -n --arg person "$1" '{ user_id: $person }' | as "$3" POST "rooms/$2/invite" > /dev/null
  echo '{}' | as "$1" POST "join/$2" > /dev/null
}

chat() { otium-chat --homeserver "$api" "$@"; }

case $command in
  create)
    save_password "$passwords/$login"
    found=$(curl -sS -o /dev/null -w '%{http_code}' -H @"$auth" "$api/_synapse/admin/v2/users/$user")
    if [[ $found == 200 ]]; then
      jq -R '{ new_password: ., logout_devices: false }' "$passwords/$login" \
        | call POST "/_synapse/admin/v1/reset_password/$user" > /dev/null
      exit
    fi
    [[ $found == 404 ]]
    jq -R --arg name "$3" '{ password: ., displayname: $name, admin: false }' "$passwords/$login" \
      | call PUT "/_synapse/admin/v2/users/$user" > /dev/null
    ;;
  picture)
    has=$(echo | call GET "/_synapse/admin/v2/users/$user" | jq -r '.avatar_url // empty')
    sum=$(sha256sum < "$3")
    [[ -z $has || $sum != "$(cat "$passwords/$login.picture" 2> /dev/null)" ]] || exit 0
    url=$(curl -sS --fail-with-body -H @"$auth" -H "Content-Type: image/png" --data-binary @"$3" "$api/_matrix/media/v3/upload" | jq -r .content_uri)
    jq -n --arg url "$url" '{ avatar_url: $url }' | call PUT "/_synapse/admin/v2/users/$user" > /dev/null
    echo "$sum" > "$passwords/$login.picture"
    ;;
  new-password)
    # Reason: saved before it's applied, so a retry after a crash applies the same one
    save_password "$passwords/$login.new"
    jq -R '{ new_password: ., logout_devices: false }' "$passwords/$login.new" \
      | call POST "/_synapse/admin/v1/reset_password/$user" > /dev/null
    # Reason: logout_devices would take the home's own device too, and with it the keys that only wait there. By its id, as
    # whoever has the lost phone can give it any name
    own=$(cat "$devices/$login/device-id" 2> /dev/null) || own=
    echo | call GET "/_synapse/admin/v2/users/$user/devices" | jq --arg own "$own" '{ devices: [.devices[].device_id | select(. != $own)] }' \
      | call POST "/_synapse/admin/v2/users/$user/delete_devices" > /dev/null
    # Reason: it still locks the keys, until `keys` has moved them to the new one and removes it
    [[ -e $passwords/$login.old ]] || ln "$passwords/$login" "$passwords/$login.old"
    mv "$passwords/$login.new" "$passwords/$login"
    ;;
  keys)
    result=0
    { [[ ! -e $passwords/$login.old ]] || chat new-phrase "$login" --keys "$devices/$login"; } &&
      chat identity "$login" --keys "$devices/$login" || result=$?
    [[ $result == 4 ]] || exit $result
    # Reason: their own identity can't sign it, and an app sends nothing while they have a device that isn't signed
    chat forget "$login" --keys "$devices/$login"
    "$0" notice "$login" "keys-$(stat -c %Y "$passwords/$login")" \
      "You've locked your chats with a recovery key of your own, so your home's password doesn't open them. A new phone will ask you for that key. Keep it somewhere safe: nobody else has it, not even your home." \
      "Has protegido tus chats con una clave de recuperación propia, así que la contraseña de tu casa no los abre. Un teléfono nuevo te pedirá esa clave. Guárdala en un lugar seguro: nadie más la tiene, ni siquiera tu casa."
    ;;
  own-keys)
    result=0
    chat identity "$login" --keys "$devices/$login" || result=$?
    [[ $result == 4 ]] || exit $result
    # Reason: an agent's device is signed with the keys that go now (agent-keys.sh)
    rm -f "$devices/$login/openclaw-device.json"
    chat identity "$login" --keys "$devices/$login" --start-over
    ;;
  notice)
    room=$(cat "$passwords/otium.room")
    bring_in "$user" "$room" "@otium:$DOMAIN"
    chat notice otium "$room" "$3" "$4" "$5" --keys "$devices/otium"
    ;;
  chat)
    room=$passwords/$login.room owner="@$3:$DOMAIN" id=
    [[ -e $room ]] && exit
    # Reason: a chat they have is the one to go on with: one that a power cut left half made, or Synapse's own notices
    rooms=$(echo | call GET "/_synapse/admin/v1/users/$user/joined_rooms" | jq -r '.joined_rooms[]')
    for known in $rooms; do
      state=$(echo | call GET "/_synapse/admin/v1/rooms/$known/state")
      if jq -e --arg owner "$owner" 'any(.state[]; .type == "m.room.member" and .state_key == $owner)' <<< "$state" > /dev/null; then id=$known; fi
    done
    if [[ -z $id ]]; then
      options='{ preset: "trusted_private_chat" }'
      # Reason: nobody reads what the owner would write to it
      [[ $login != otium ]] || options='{ preset: "private_chat", power_level_content_override: { users_default: -10 } }'
      id=$(jq -n --arg owner "$owner" "$options + { is_direct: true, invite: [\$owner] }" | as "$user" POST createRoom | jq -r .room_id)
    fi
    bring_in "$owner" "$id" "$user"
    direct() { # whose list of direct chats, with whom
      local list
      list=$(echo '{}' | as "$1" GET "user/$1/account_data/m.direct" 2> /dev/null) || list='{}'
      jq --arg with "$2" --arg id "$id" '.[$with] = ((.[$with] // []) + [$id] | unique)' <<< "$list" \
        | as "$1" PUT "user/$1/account_data/m.direct" > /dev/null
    }
    direct "$owner" "$user"
    direct "$user" "$owner"
    echo "$id" > "$room.tmp"
    sync "$room.tmp"
    mv "$room.tmp" "$room"
    ;;
  encrypt)
    room=$(cat "$passwords/$login.room")
    state=$(echo | call GET "/_synapse/admin/v1/rooms/$room/state")
    if jq -e 'any(.state[]; .type == "m.room.encryption")' <<< "$state" > /dev/null; then exit; fi
    echo '{ "algorithm": "m.megolm.v1.aes-sha2" }' | as "$user" PUT "rooms/$room/state/m.room.encryption" > /dev/null
    ;;
  say) chat say "$login" "$(cat "$passwords/$login.room")" --keys "$devices/$login" ;;
  devices)
    echo | call GET "/_synapse/admin/v2/users/$user/devices" \
      | jq '[.devices[] | select(.display_name // "" | startswith("OTIUM home") | not)] | length' # as chat/src/device.rs names them
    ;;
  messages)
    echo | call GET "/_synapse/admin/v1/rooms/$(cat "$passwords/$login.room")/messages?dir=b&limit=1&filter=%7B%22types%22%3A%5B%22m.room.message%22%2C%22m.room.encrypted%22%5D%7D" \
      | jq '.chunk | length'
    ;;
  *) echo "unknown command: $command" >&2; exit 2 ;;
esac
