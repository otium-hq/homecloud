# Once the gateway runs: after a power cut each agent asks again for what it was answering, unless OpenClaw goes on with it, and
# for what came in meanwhile, which OpenClaw takes for history. And "Your home" says so when one can't chat (agent-keys.sh).
devices=/var/lib/otium-chat

# Reason: only now they'd get what the owner sends again
curl -sS --fail -o /dev/null --max-time 10 --retry 200 --retry-delay 5 --retry-max-time 900 --retry-all-errors "$OPENCLAW/readyz"
ready=$(date +%s%3N)
started=$(date -d "$(docker inspect -f '{{.State.StartedAt}}' openclaw)" +%s%3N)
failed=0
out=0
asking=()
for login in $AGENTS; do
  if [[ ! -e $devices/$login/out ]]; then
    # Reason: at once for all. Each watches for 30 seconds what OpenClaw goes on with (taken-plugin), before it asks for the rest
    otium-chat missed "$login" --keys "$devices/$login" --started "$started" --ready "$ready" --taken /var/lib/openclaw/state/otium-taken --begun $devices/begun &
    asking+=("$!")
  fi
done
for login in $AGENTS; do
  if [[ -e $devices/$login/out ]]; then
    out=1
    otium-matrix-account notice "$(jq -r .owner_login /var/lib/otium/home.json)" "out-$login-$(stat -c %Y "$devices/$login/out")" \
      "${login^} can't chat right now, because its encryption keys couldn't be set up. The others aren't affected. Until it's back, its reminders won't reach you. When you restart your home server, it tries again." \
      "${login^} no puede chatear ahora mismo, porque no se pudieron preparar sus claves de cifrado. A los demás no les afecta. Hasta que vuelva, no te llegarán sus recordatorios. Cuando reinicies el servidor de tu casa, lo intentará de nuevo." || failed=1
  fi
done
for one in "${asking[@]}"; do wait "$one" || failed=1; done
# Reason: one that's out asks once it's back
(( failed || out )) || rm -f $devices/begun
exit $failed
