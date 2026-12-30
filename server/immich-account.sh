# otium-immich-account create LOGIN NAME    make the owner's account if Immich has none, with the password on stdin. DOMAIN
#                                           is the home's. Their sign-in name is LOGIN@DOMAIN, a name only: Immich sends no mail
# The password it has goes in /var/lib/otium/immich/LOGIN. Needs Immich running.
umask 077
command=$1 login=$2 name=${3:-}
password=$(cat)
saved=/var/lib/otium/immich
mkdir -p $saved

case $command in
  create)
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
    # Caddy lets visitors through to Immich from now on (immich.nix). Reason: only once the running Immich says it has its
    # admin; it's in /run, so after a restart nothing says so until the running one does again
    [[ $(curl -sS --fail "$IMMICH/server/config" | jq .isInitialized) == true ]]
    install -m 644 /dev/null "$MADE" # Reason: Caddy runs as its own user, and takes a file it can't read for no file
    ;;
  *) echo "unknown command: $command" >&2; exit 2 ;;
esac
