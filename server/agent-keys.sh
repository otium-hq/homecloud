# Before the gateway starts, each agent gets an encryption device that OpenClaw can go on with. After a clean stop that's the
# one it has. After any other its keys may be older than what it has already sent, and OpenClaw refuses them. So the agent
# signs in as a new device, and takes its keys from the home (readme.md, "Encryption keys"). A first start is the same.
devices=/var/lib/otium-chat
passwords=/var/lib/otium/matrix
state=/var/lib/openclaw/state
answer=$RUNTIME_DIRECTORY/setup.json
umask 077

mkdir -p $devices
# What OpenClaw takes from now on goes into a new file (taken-plugin). agents-back.sh needs to know what it was answering before
if [[ -e $state/otium-taken ]]; then
  { cat $state/otium-taken; echo; } >> $devices/begun # a power cut can leave half a line at its end
  sync $devices/begun
  rm $state/otium-taken
fi
[[ -e $devices/agents-stopped ]] || rm -f $devices/*/openclaw-device.json
# Reason: before OpenClaw writes anything, or the next power cut would pass for a clean stop
rm -f $devices/agents-stopped
sync $devices

configure() { # jq's options and words, for openclaw.json
  jq "$@" $state/openclaw.json > "$RUNTIME_DIRECTORY/openclaw.json"
  install -m 600 -o 1000 -g 1000 "$RUNTIME_DIRECTORY/openclaw.json" $state/openclaw.json
  rm "$RUNTIME_DIRECTORY/openclaw.json"
}
# Reason: with this one in its settings OpenClaw doesn't sign in by itself, which would make another
use_device() { # login
  # shellcheck disable=SC2016 # jq's own
  configure --arg login "$1" --slurpfile device "$devices/$1/openclaw-device.json" '.channels.matrix.accounts[$login] += $device[0]'
}

new_device() { # login
  local result=0
  otium-chat new-device "$1" --keys "$devices/$1" --state $state || result=$?
  [[ $result == 4 ]] || return $result
  # Only an agent's: nobody but the home ever has its keys
  otium-chat identity "$1" --keys "$devices/$1" --start-over && otium-chat new-device "$1" --keys "$devices/$1" --state $state
}

# Reason: after a power cut OpenClaw's commands refuse to work until the lock of its last run is 90 seconds old, and a home can
# be back sooner. Its docs say not to delete the lock ("Gateway lock")
wait_for_lock() {
  local waited=0
  while (( waited < 95 )) && [[ -n $(find $state/tmp -name 'state.*.lock' -newermt '-92 seconds' 2> /dev/null) ]]; do
    sleep 1
    waited=$((waited + 1))
  done
  (( waited == 0 )) || echo "waited ${waited}s for the lock of OpenClaw's last run"
}

said() { sed -n '/^{$/,/^}$/p' "$answer"; }
# OpenClaw's own setup signs the device. Its command can go on for minutes after its answer, but by then everything is on disk
set_up() { # login
  local login=$1 start client
  wait_for_lock
  start=$SECONDS
  docker rm -f openclaw-setup > /dev/null 2>&1 || true
  "$OPENCLAW_SETUP" "$login" > "$answer" < "$passwords/$login.recovery" &
  client=$!
  until said | jq -e .success > /dev/null 2>&1 || ! kill -0 $client 2> /dev/null || (( SECONDS - start > 180 )); do sleep 1; done
  docker stop -t 5 openclaw-setup > /dev/null 2>&1 || true
  wait $client || true
  echo "$login: $(said | jq -c '{ success, error: .bootstrap.error }') after $((SECONDS - start))s"
  said | jq -e '.success == true' > /dev/null
}

# Reason: without Synapse every agent would fail. systemd tries again
curl -sS --fail -o /dev/null --max-time 10 --retry 60 --retry-delay 2 --retry-max-time 120 --retry-all-errors "$SYNAPSE/health"
for login in $AGENTS; do
  for _ in 1 2; do
    [[ ! -e $devices/$login/openclaw-device.json ]] || break
    if new_device "$login" && use_device "$login" && set_up "$login"; then break; fi
    rm -f "$devices/$login/openclaw-device.json"
  done
  if [[ -e $devices/$login/openclaw-device.json ]]; then
    use_device "$login"
    rm -f "$devices/$login/out"
  else
    [[ -e $devices/$login/out ]] || install -D /dev/null "$devices/$login/out" # agents-back.sh tells the owner
    # Reason: the others can still chat. With this one on, OpenClaw would make keys of its own for it
    echo "$login stays out of the chat until the next start" >&2
    # shellcheck disable=SC2016 # jq's own
    configure --arg login "$login" '.channels.matrix.accounts[$login].enabled = false'
  fi
done
# Reason: cut off before this, a new device may not be signed yet, and that's no clean stop either
touch "$RUNTIME_DIRECTORY/agents-ready"
