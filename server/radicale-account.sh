# otium-radicale-account create LOGIN          make the login, a calendar and an address book if they're missing; safe
#                                              to run at every boot. Needs Radicale running
# otium-radicale-account new-password LOGIN    a new password; the old one stops at once. Safe to repeat after a failure
# The password is in /var/lib/otium/radicale/LOGIN.
umask 077
command=$1 login=$2
passwords=/var/lib/otium/radicale
users=/var/lib/radicale/logins/users
mkdir -p $passwords

save_password() { # file
  [[ -s $1 ]] && return
  openssl rand -hex 32 > "$1.tmp"
  sync "$1.tmp"
  mv "$1.tmp" "$1"
}

write_login() { # password file
  { awk -F: -v login="$login" '$1 != login' $users; echo "$login:$(mkpasswd -m bcrypt -s < "$1")"; } > $users.tmp
  chown 1000:1000 $users.tmp
  sync $users.tmp
  mv $users.tmp $users
}

# Makes a collection; 201 is made, 405 is already there
collection() { # name, type, its XML namespace
  code=$(curl -sS -o /dev/null -w '%{http_code}' -X MKCOL --data @- "http://127.0.0.1:$PORT/$login/$1/" \
    -K <(echo "user = \"$login:$(cat "$passwords/$login")\"") <<EOF
<mkcol xmlns="DAV:"><set><prop><resourcetype><collection/><$2 xmlns="$3"/></resourcetype><displayname>${1^}</displayname></prop></set></mkcol>
EOF
  )
  [[ $code == 201 || $code == 405 ]] || { echo "making $1: $code" >&2; exit 1; }
}

case $command in
  create)
    save_password "$passwords/$login"
    grep -q "^$login:" $users || write_login "$passwords/$login"
    collection calendar calendar urn:ietf:params:xml:ns:caldav
    collection contacts addressbook urn:ietf:params:xml:ns:carddav
    ;;
  new-password)
    # Reason: saved before it's applied, so a retry after a crash applies the same one
    save_password "$passwords/$login.new"
    write_login "$passwords/$login.new"
    mv "$passwords/$login.new" "$passwords/$login"
    ;;
  *) echo "unknown command: $command" >&2; exit 2 ;;
esac
