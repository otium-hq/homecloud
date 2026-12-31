# otium-vaultwarden-account create LOGIN NAME    make the owner's account if the vault has none, with the password on stdin.
#                                                DOMAIN is the home's. Their sign-in name is LOGIN@DOMAIN, and never changes
# otium-vaultwarden-account new-password LOGIN   give the account the password in /var/lib/otium/vaultwarden/LOGIN.new. Every
#                                                app that was signed in is out
# The password it has goes in /var/lib/otium/vaultwarden/LOGIN. Needs Vaultwarden running.
umask 077
command=$1 login=$2 name=${3:-}
saved=/var/lib/otium/vaultwarden
mkdir -p $saved

# Reason: as its own user, so Postgres lets us in without a password
sql() { runuser -u vaultwarden -- psql -qAt -v ON_ERROR_STOP=1 -d vaultwarden -c "$1"; }
# Reason: passwords go on stdin, where no other user on the server can read them
bitwarden() { node "$ACCOUNT" "$1" "$login@$DOMAIN" "$name"; }

change_password() { # to the one in $login.new
  rm -f "$OPEN"
  # Reason: a mistake here would cost the owner every login. So the account stays as it was beside the new one, until a login
  # has been read with the new password. One that's there already is from a try that a power cut ended
  sql 'CREATE TABLE IF NOT EXISTS before_new_password AS TABLE users'
  # Reason: another new phone can come before the next try, with a password of its own in $login.new. Then only this file still
  # has the one that the vault took
  cat "$saved/$login.new" >> "$saved/$login.tried"
  sync "$saved/$login.tried"
  if cat "$saved/$login"{.new,,.tried} | bitwarden change; then
    sql 'DROP TABLE before_new_password'
    mv "$saved/$login.new" "$saved/$login"
    sync "$saved"
    rm "$saved/$login.tried"
  else
    sql 'UPDATE users SET (password_hash, password_iterations, akey) = (b.password_hash, b.password_iterations, b.akey)
           FROM before_new_password b WHERE users.uuid = b.uuid;
         DROP TABLE before_new_password'
    return 1
  fi
}

case $command in
  create)
    password=$(cat)
    if [[ $(sql 'SELECT count(*) FROM users') == 0 ]]; then bitwarden make <<< "$password"; fi
    # Reason: also when the account was made but the server stopped before it kept the password
    if [[ ! -s $saved/$login ]]; then
      echo "$password" > "$saved/$login.tmp"
      sync "$saved/$login.tmp"
      mv "$saved/$login.tmp" "$saved/$login"
    fi
    [[ ! -e $saved/$login.new ]] || change_password
    ;;
  new-password)
    change_password
    ;;
  *) echo "unknown command: $command" >&2; exit 2 ;;
esac
# Caddy lets visitors through from now on (vaultwarden.nix)
install -m 644 /dev/null "$OPEN" # Reason: Caddy runs as its own user, and takes a file it can't read for no file
