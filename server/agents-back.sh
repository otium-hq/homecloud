# Once the gateway runs: each agent that was cut off asks again for what came in meanwhile, which OpenClaw takes for history.
# And "Your home" says so when one can't chat (agent-keys.sh).
devices=/var/lib/otium-chat

# Reason: only now they'd get what the owner sends again
curl -sS --fail -o /dev/null --max-time 10 --retry 200 --retry-delay 5 --retry-max-time 900 --retry-all-errors "$OPENCLAW/readyz"
ready=$(date +%s%3N)
started=$(date -d "$(docker inspect -f '{{.State.StartedAt}}' openclaw)" +%s%3N)
for login in $AGENTS; do
  if [[ -e $devices/$login/out ]]; then
    otium-matrix-account notice "$(jq -r .owner_login /var/lib/otium/home.json)" "out-$login-$(stat -c %Y "$devices/$login/out")" \
      "${login^} can't chat right now, because its encryption keys couldn't be set up. The others aren't affected. When you restart your home server, it tries again." \
      "${login^} no puede chatear ahora mismo, porque no se pudieron preparar sus claves de cifrado. A los demás no les afecta. Cuando reinicies el servidor de tu casa, lo intentará de nuevo."
  elif [[ -e $devices/$login/off-since ]]; then
    otium-chat missed "$login" --keys "$devices/$login" --started "$started" --ready "$ready"
  fi
done
