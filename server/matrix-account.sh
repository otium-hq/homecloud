# otium-matrix-account create LOGIN NAME     make the account if it's missing, and give it its password again if somebody
#                                            changed it in an app; signs nobody out, safe to run at every boot
# otium-matrix-account picture LOGIN PNG     its picture, if it doesn't have this one yet
# otium-matrix-account new-password LOGIN    a new password, which signs out every device; safe to repeat after a failure
# otium-matrix-account notice LOGIN ID ENGLISH SPANISH  a message from the server itself, once per ID, in the owner's language
# otium-matrix-account chat LOGIN OWNER      an open chat between the two, once; the owner has nothing to accept
# otium-matrix-account say LOGIN             writes stdin in that open chat
# otium-matrix-account devices LOGIN         how many apps this account is signed in on
# otium-matrix-account messages LOGIN        0 while that open chat is empty, 1 when somebody has written there
# The password is in /var/lib/otium/matrix/LOGIN. Needs DOMAIN, and Synapse running.
umask 077
command=$1 login=$2
api=http://127.0.0.1:$PORT
passwords=/var/lib/otium/matrix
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
    jq -R '{ new_password: ., logout_devices: true }' "$passwords/$login.new" \
      | call POST "/_synapse/admin/v1/reset_password/$user" > /dev/null
    mv "$passwords/$login.new" "$passwords/$login"
    ;;
  notice)
    text=$4
    # Sign-up keeps what the newest phone speaks; before the first phone there's no file, and it's English
    if [[ $(cat /var/lib/signup/language 2> /dev/null) == es ]]; then text=$5; fi
    jq -n --arg user "$user" --arg text "$text" '{ user_id: $user, content: { msgtype: "m.text", body: $text } }' \
      | call PUT "/_synapse/admin/v1/send_server_notice/$3" > /dev/null
    ;;
  chat)
    room=$passwords/$login.room owner="@$3:$DOMAIN"
    [[ -e $room ]] && exit
    # Reason: a power cut halfway must not leave the owner with two chats
    id=$(cat "$room.tmp" 2> /dev/null) || true
    if [[ $id != '!'* ]]; then
      id=$(jq -n --arg owner "$owner" '{ preset: "trusted_private_chat", is_direct: true, invite: [$owner] }' \
        | as "$user" POST createRoom | jq -r .room_id)
      echo "$id" > "$room.tmp"
      sync "$room.tmp"
    fi
    echo '{}' | as "$owner" POST "join/$id" > /dev/null
    direct() { # whose list of direct chats, with whom
      local list
      list=$(echo '{}' | as "$1" GET "user/$1/account_data/m.direct" 2> /dev/null) || list='{}'
      jq --arg with "$2" --arg id "$id" '.[$with] = ((.[$with] // []) + [$id] | unique)' <<< "$list" \
        | as "$1" PUT "user/$1/account_data/m.direct" > /dev/null
    }
    direct "$owner" "$user"
    direct "$user" "$owner"
    mv "$room.tmp" "$room"
    ;;
  say)
    jq -Rs '{ msgtype: "m.text", body: . }' \
      | as "$user" PUT "rooms/$(cat "$passwords/$login.room")/send/m.room.message/$(date +%s%N)" > /dev/null
    ;;
  devices) echo | call GET "/_synapse/admin/v2/users/$user/devices" | jq .total ;;
  messages)
    echo | call GET "/_synapse/admin/v1/rooms/$(cat "$passwords/$login.room")/messages?dir=b&limit=1&filter=%7B%22types%22%3A%5B%22m.room.message%22%5D%7D" \
      | jq '.chunk | length'
    ;;
  *) echo "unknown command: $command" >&2; exit 2 ;;
esac
