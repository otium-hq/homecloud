# otium-paperless-account create LOGIN NAME     make the account if it's missing, and give it its password again if somebody
#                                               changed it in Paperless; the phone app stays in, safe to run at every boot
# otium-paperless-account new-password LOGIN    a new password, which signs out every device; safe to repeat after a failure
# The password is in /var/lib/otium/paperless/LOGIN, and the token its phone app signs in with in LOGIN.token. Needs Paperless running.
umask 077
command=$1 login=$2 name=${3:-}
passwords=/var/lib/otium/paperless
mkdir -p $passwords

save_password() { # file
  [[ -s $1 ]] && return
  openssl rand -hex 32 > "$1.tmp"
  sync "$1.tmp"
  mv "$1.tmp" "$1"
}

# Runs Python inside Paperless, with the password on stdin, then keeps the account's app token. As Paperless's own user, the one Postgres lets in
paperless() {
  local token
  token=$(docker exec -i -u "$(id -u paperless)" -e LOGIN="$login" -e NAME="$name" paperless python3 manage.py shell -v 0 -c "
import os, sys
from django.contrib.auth.models import User
from django.db import transaction
from rest_framework.authtoken.models import Token
login, name, password = os.environ['LOGIN'], os.environ['NAME'], sys.stdin.read().strip()
$1
print(Token.objects.get_or_create(user=User.objects.get(username=login))[0].key)")
  [[ $token =~ ^[0-9a-f]{40}$ ]] || { echo "Paperless gave no token" >&2; return 1; }
  echo "$token" > "$passwords/$login.token.tmp"
  sync "$passwords/$login.token.tmp"
  mv "$passwords/$login.token.tmp" "$passwords/$login.token"
}

case $command in
  create)
    save_password "$passwords/$login"
    paperless "
user = User.objects.filter(username=login).first()
if not user:
    User.objects.create_superuser(login, password=password, first_name=name)
elif not user.check_password(password):
    user.set_password(password)
    user.save()" < "$passwords/$login"
    ;;
  new-password)
    # Reason: saved before it's applied, so a retry after a crash applies the same one
    save_password "$passwords/$login.new"
    # Reason: the app signs in with a token, which a new password alone leaves working
    paperless "
with transaction.atomic():
    user = User.objects.get(username=login)
    user.set_password(password)
    user.save()
    Token.objects.filter(user=user).delete()" < "$passwords/$login.new"
    mv "$passwords/$login.new" "$passwords/$login"
    ;;
  *) echo "unknown command: $command" >&2; exit 2 ;;
esac
