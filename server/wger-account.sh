# otium-wger-account create LOGIN NAME      make the account if it isn't there, with the password on stdin. TZ is the home's time zone
# otium-wger-account new-password LOGIN     give it the password on stdin, which signs every device out
# The token its devices and Atlas sign in with goes in /var/lib/otium/wger/LOGIN.token. Needs wger running.
umask 077
command=$1 login=$2 name=${3:-}
tokens=/var/lib/otium/wger
mkdir -p $tokens

# Runs Python inside wger, which reads the password from stdin, then keeps the account's token
wger() {
  local token
  token=$(docker exec -i -e LOGIN="$login" -e NAME="$name" wger python3 manage.py shell -v 0 -c "
import os, sys
from django.contrib.auth.models import User
from django.db import transaction
from rest_framework.authtoken.models import Token
login, name, password = os.environ['LOGIN'], os.environ['NAME'], sys.stdin.read().rstrip('\n')
assert password, 'no password on stdin'
$1
print(Token.objects.get_or_create(user=User.objects.get(username=login))[0].key)")
  [[ $token =~ ^[0-9a-f]{40}$ ]] || { echo "wger gave no token" >&2; return 1; }
  echo "$token" > "$tokens/$login.token.tmp"
  sync "$tokens/$login.token.tmp"
  mv "$tokens/$login.token.tmp" "$tokens/$login.token"
}

case $command in
  create)
    # Reason: a new account counts in kg, so "I weigh 180" from an owner in the US would be 180 kg. Only here, so their own choice stays
    unit=kg
    if [[ ${TZ:-} == US/* ]] || awk -v zone="${TZ:-}" '$1 == "US" && $3 == zone { found = 1 } END { exit !found }' "$ZONES"; then unit=lb; fi
    wger "
from wger.measurements.models import Category
if not User.objects.filter(username=login).exists():
    with transaction.atomic():
        user = User.objects.create_user(login, password=password, first_name=name)
        user.userprofile.weight_unit = '$unit'
        user.userprofile.save()
        Category.objects.filter(user=user, metric_type='body_weight').update(unit='$unit')
# The account every new wger starts with. Nobody can be called admin here (check-home.nix)
User.objects.filter(username='admin').delete()"
    ;;
  new-password)
    # Reason: the devices sign in with a token, which a new password alone leaves working
    wger "
with transaction.atomic():
    user = User.objects.get(username=login)
    user.set_password(password)
    user.save()
    Token.objects.filter(user=user).delete()"
    ;;
  *) echo "unknown command: $command" >&2; exit 2 ;;
esac
