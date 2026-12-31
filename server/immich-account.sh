# otium-immich-account create LOGIN NAME    make the owner's account if Immich has none, with the password on stdin. DOMAIN
#                                           is the home's. Their sign-in name is LOGIN@DOMAIN, a name only: Immich sends no mail
# otium-immich-account new-password LOGIN   give the account the password in /var/lib/otium/immich/LOGIN.new, and sign out
#                                           every phone and browser that was signed in
# The password it has goes in /var/lib/otium/immich/LOGIN. Needs Immich running.
umask 077
command=$1 login=$2 name=${3:-}
saved=/var/lib/otium/immich
mkdir -p $saved

change_password() { # to the one in $login.new
  new=$saved/$login.new token=
  # Reason: the old password signs in, or the new one when a crash came after Immich took it
  for known in "$saved/$login" "$new"; do
    if token=$(jq -Rn --arg email "$login@$DOMAIN" '{email: $email, password: input}' < "$known" |
      curl -sS --fail --json @- "$IMMICH/auth/login" | jq -er .accessToken); then break; fi
  done
  [[ -n $token ]]
  # Reason: printf is the shell's own, so the token is in no process's arguments
  bearer() { printf 'Authorization: Bearer %s' "$token"; }
  # Reason: a new password alone leaves the lost phone signed in
  cat "$known" "$new" | jq -Rn '{password: input, newPassword: input, invalidateSessions: true}' |
    curl -sS --fail -o /dev/null -H @<(bearer) --json @- "$IMMICH/auth/change-password"
  curl -sS --fail -o /dev/null -H @<(bearer) -X POST "$IMMICH/auth/logout"
  mv "$new" "$saved/$login"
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
    [[ ! -e $saved/$login.new ]] || change_password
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
