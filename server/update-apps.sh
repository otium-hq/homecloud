# Exit 0 once every app works. It waits as long as it takes; the caller sets the limit, and finds what it still waited for in
# /var/lib/otium-update/waiting-for.
waiting_for() { echo "$1" > /var/lib/otium-update/waiting-for; }

# Reason: this unit is done only when Synapse, Paperless and Radicale answer and the owner's account works in each
waiting_for accounts
until systemctl is-active --quiet owner-accounts.service; do sleep 5; done
for app in "${!URLS[@]}"; do
  waiting_for "$app"
  until curl -sS --fail -o /dev/null --max-time 10 "http://127.0.0.1:${URLS[$app]}"; do sleep 5; done
done
