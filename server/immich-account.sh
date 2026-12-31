# otium-immich-account create LOGIN NAME    make the owner's account if Immich has none, with the password on stdin, and give
#                                           it its password and name again if somebody changed them in Immich. DOMAIN is the
#                                           home's. Their sign-in name is LOGIN@DOMAIN, a name only: Immich sends no mail
# otium-immich-account new-password LOGIN   give the account the password in /var/lib/otium/immich/LOGIN.new, and sign out
#                                           every phone and browser that was signed in
# The password it has goes in /var/lib/otium/immich/LOGIN. Needs Immich running.
umask 077
command=$1 login=$2 name=${3:-}
saved=/var/lib/otium/immich
mkdir -p $saved

# Reason: the owner can have changed the password in Immich, or the address they sign in with, and its API takes a new password
# only from somebody who has the old one. This is what its own reset-admin-password does, which wants a person at the keyboard
# (tests/immich.nix turns red when an update moves the table). create writes both at every start of the home, changed or not
owner="(SELECT id FROM \"user\" WHERE \"isAdmin\" ORDER BY \"createdAt\" LIMIT 1)"
give_password() { # file, what else to do with the account
  local hash
  hash=$(mkpasswd -m bcrypt -R 10 -s < "$1")
  # Reason: on stdin, where no other user on the server can read it
  runuser -u immich -- psql -q1 -v ON_ERROR_STOP=1 -d immich <<< "UPDATE \"user\" SET email = lower('$login@$DOMAIN'), password = '$hash' WHERE id = $owner; ${2:-}"
}

change_password() { # to the one in $login.new
  # Reason: a new password alone leaves the lost phone signed in
  give_password "$saved/$login.new" "DELETE FROM session WHERE \"userId\" = $owner"
  mv "$saved/$login.new" "$saved/$login"
}

case $command in
  create)
    password=$(cat)
    if [[ $(curl -sS --fail "$IMMICH/server/config" | jq .isInitialized) == false ]]; then
      # Reason: the password goes on stdin, where no other user on the server can read it
      jq -nR --arg email "$login@$DOMAIN" --arg name "$name" '{email: $email, name: $name, password: input}' <<< "$password" |
        curl -sS --fail -o /dev/null --json @- "$IMMICH/auth/admin-sign-up"
    fi
    # Reason: also when the account was made but the server stopped before it kept the password
    if [[ ! -s $saved/$login ]]; then
      echo "$password" > "$saved/$login.tmp"
      sync "$saved/$login.tmp"
      mv "$saved/$login.tmp" "$saved/$login"
    fi
    # Reason: a restore can bring back a database that knows an older password than the home's (restore-photos.sh)
    if [[ -e $saved/$login.new ]]; then change_password; else give_password "$saved/$login"; fi
    # Caddy lets visitors through to Immich from now on (immich.nix). Reason: only once the running Immich says it has its
    # admin; it's in /run, so after a restart nothing says so until the running one does again
    [[ $(curl -sS --fail "$IMMICH/server/config" | jq .isInitialized) == true ]]
    install -m 644 /dev/null "$MADE" # Reason: Caddy runs as its own user, and takes a file it can't read for no file
    ;;
  new-password)
    change_password
    ;;
  *) echo "unknown command: $command" >&2; exit 2 ;;
esac
