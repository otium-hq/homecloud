# otium-matrix-account create LOGIN NAME     make the account if it's missing; safe to run at every boot
# otium-matrix-account new-password LOGIN    a new password, which signs out every device; safe to repeat after a failure
# otium-matrix-account notice LOGIN ID TEXT  a message from the server itself, once per ID
# The password is in /var/lib/otium/matrix/LOGIN. Needs DOMAIN, and Synapse running.
umask 077
command=$1 login=$2
api=http://127.0.0.1:$PORT
passwords=/var/lib/otium/matrix
user="@$login:$DOMAIN"
mkdir -p $passwords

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

case $command in
  create)
    save_password "$passwords/$login"
    found=$(curl -sS -o /dev/null -w '%{http_code}' -H @"$auth" "$api/_synapse/admin/v2/users/$user")
    [[ $found == 200 ]] && exit
    [[ $found == 404 ]]
    jq -R --arg name "$3" '{ password: ., displayname: $name, admin: false }' "$passwords/$login" \
      | call PUT "/_synapse/admin/v2/users/$user" > /dev/null
    ;;
  new-password)
    # Reason: saved before it's applied, so a retry after a crash applies the same one
    save_password "$passwords/$login.new"
    jq -R '{ new_password: ., logout_devices: true }' "$passwords/$login.new" \
      | call POST "/_synapse/admin/v1/reset_password/$user" > /dev/null
    mv "$passwords/$login.new" "$passwords/$login"
    ;;
  notice)
    jq -n --arg user "$user" --arg text "$4" '{ user_id: $user, content: { msgtype: "m.text", body: $text } }' \
      | call PUT "/_synapse/admin/v1/send_server_notice/$3" > /dev/null
    ;;
  *) echo "unknown command: $command" >&2; exit 2 ;;
esac
