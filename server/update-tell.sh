# What the updater (update.sh, which this goes in front of) tells the owner, and us.
notice() { otium-matrix-account notice "$(jq -r .owner_login /var/lib/otium/home.json)" "$@"; } # ID ENGLISH SPANISH, to the owner

lost_phone() { # tell the owner what a phone that's being signed out may still get into
  local app in=()
  [[ -e /var/lib/signup/sign-out ]] || return 0
  for app in "Mercury's browser" notifications chat documents calendar health photos vault; do [[ -e /var/lib/otium/sign-out/$app ]] || in+=("$app"); done
  notice "lost-phone-$RELEASE" "Your old phone may still get into: $(join "${in[@]}"). Your home keeps trying to sign it out." \
    "Tu teléfono anterior quizá todavía tenga acceso a: $(in_spanish "$(join "${in[@]}")"). Tu casa sigue intentando desconectarlo."
}

join() { local list; list=$(printf ', %s' "$@"); echo "${list:2}"; }

report() { # the release, and "ok" or what didn't work. Nothing that says which home, not even curl's name
  [[ -n $REPORTS ]] || return 0
  curl -sS --max-time 20 --user-agent "" -o /dev/null "$URL/result/$1/$2" || true
}
