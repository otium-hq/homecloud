# otium-copy [for-update]    copy everything a home would miss into /var/lib/otium-copy, while its apps run. For the backup
#                            and the updater. Immich's, Paperless's, Synapse's, Vaultwarden's and wger's files are only listed in copy.nix:
#                            they're written once or replaced whole. Only Immich's thumbnails and video copies are rewritten in
#                            place, when it makes them again, and it can. For an update the agents are stopped, and stay
#                            off, and Immich's database is in it, which has a backup of its own (photo-backup.sh)
# Exit 1: some app gave no copy. Its last good one stays, and /var/lib/otium-copy/failed names it.
umask 077
copy=/var/lib/otium-copy
for_update=${1:-}
mkdir -p $copy
printf "everything (it stopped halfway)" > $copy/failed # until the end says otherwise
cd /

database() { # name, more pg_dump options
  # Reason: uncompressed, so restic sees which parts didn't change
  runuser -u postgres -- pg_dump -Fc -Z0 "${@:2}" "$1" > "$copy/$1.dump.tmp" && mv "$copy/$1.dump.tmp" "$copy/$1.dump"
}

calendar() {
  # Reason: Radicale takes this lock for every write (its docs, "Locking"), so nobody saves halfway through
  flock --shared --timeout 60 /var/lib/radicale/data/collections/.Radicale.lock \
    rsync -a --delete /var/lib/radicale/ $copy/radicale/
}

agents() {
  # Reason: OpenClaw goes on with its archive when a copy is stopped halfway, so the next one needs a name of its own
  local new=$copy/openclaw.new archive=/tmp/otium-copy-$$.tar.gz
  rm -rf $new && mkdir -p $new/state &&
    # Reason: a command while OpenClaw starts can take its database, and then it can't start. Not /readyz, which also says no
    # while the chat is broken, and then there'd be no copies
    curl -sf -m 10 -o /dev/null --retry 60 --retry-delay 2 --retry-max-time 120 --retry-all-errors "$AGENTS/startupz" &&
    # Reason: a broken app can also hang, and then the others would never be copied
    timeout 600 docker exec openclaw sh -c "rm -f /tmp/otium-copy-* && openclaw backup create --output $archive" > /dev/null &&
    # Reason: unpacked, because its archive is compressed as one piece and restic would send all of it every hour.
    # Its state is six folders down: NAME/payload/posix/home/node/.openclaw
    docker exec openclaw cat $archive | tar -xz --strip-components=6 -C $new/state &&
    docker exec openclaw rm $archive &&
    cp /var/lib/openclaw/token $new/ &&
    rm -rf $copy/openclaw && mv $new $copy/openclaw
}

# Reason: OpenClaw has to run to give a copy. One that's broken can't, and would keep its home from the release that repairs
# it. The updater restarts the home anyway, so it takes the files
agents_stopped() {
  local new=$copy/openclaw.new running
  # Reason: its database must not change halfway through the copy
  running=$(docker ps -q --filter 'name=^openclaw$') && [[ -z $running ]] &&
    rm -rf $new && cp -a /var/lib/openclaw $new &&
    rm -rf $copy/openclaw && mv $new $copy/openclaw
}

agents_somehow() { if [[ $for_update == for-update ]]; then agents_stopped; else agents; fi; }

# Reason: an old one that stayed in here would replace the photos' own at a restore
photos() { if [[ $for_update == for-update ]]; then database immich; else rm -f "${copy:?}/immich.dump"; fi; }

signup() {
  mkdir -p $copy/signup && rm -f $copy/signup/* &&
    sqlite3 /var/lib/signup/signup.db ".backup $copy/signup/signup.db" || return 1
  # Reason: a sign-out that's still going on must carry on after a restore. After the database, as store.py writes it first
  if [[ -e /var/lib/signup/sign-out ]]; then touch $copy/signup/sign-out; fi
  # Reason: not a copy, because sign-up could have put a link here to a file only root can read
  if [[ $(cat /var/lib/signup/language 2> /dev/null) == es ]]; then echo es > $copy/signup/language; fi
}

passwords() { rsync -a --delete /var/lib/otium/ $copy/otium/; }
passwords_changed() { [[ -n $(rsync -ain --delete /var/lib/otium/ $copy/otium/) ]]; }

# Reason: first, or they'd write in the chat after its copy. agents_stopped looks whether it worked
[[ $for_update != for-update ]] || systemctl stop docker-openclaw.service || true

for _ in 1 2 3; do
  failed=
  part() { "${@:2}" || failed+="${failed:+, }$1"; }
  part passwords passwords
  part chat database synapse --exclude-table-data=e2e_one_time_keys_json # Synapse's docs: never restore this one
  part documents database paperless
  part health database wger
  part vault database vaultwarden
  part photos photos
  part calendar calendar
  part agents agents_somehow
  part sign-up signup
  # Reason: a sign-out in between would leave a new password beside a database that knows the old one
  passwords_changed || break
  failed="passwords (they kept changing)"
done

install -m 600 "$VERSIONS" $copy/versions.json
printf %s "$failed" > $copy/failed
if [[ -n $failed ]]; then
  echo "no copy of: $failed" >&2
  exit 1
fi
