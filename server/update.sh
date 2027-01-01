# Updates this home at night, and goes all the way back if the new release doesn't work (readme, "Update").
# otium-update download    get the next release, if there is one for this home; nothing changes yet
# otium-update install     copy the data, start the server again in the new release
# otium-update check       there: does everything work that worked before? If not, go back
# otium-update done        it works: open the front door and forget the copy
# otium-update begin       before any app starts: note that the new release runs, or, back in the old one, undo everything
# otium-update tell        tell the owner, and us, that it didn't work
umask 077
dir=/var/lib/otium-update
copied=/var/lib/otium-update/home
trying=$dir/trying # "RELEASE NEW-SYSTEM OLD-SYSTEM", from before the restart until the new release works or is undone
profile=/nix/var/nix/profiles/system
running=$(readlink -f /run/current-system)
# Reason: an app that was broken before can't be the new release's fault, so only the ones that worked have to work there
apps=(chat documents calendar health photos vault notifications agents)
always=(database network sign-up updates) # what every home needs, whatever worked before
# Reason: Nix's notes on what the download server has don't survive a power cut, and with broken notes it finds no release
# ever again. In /run they start empty after every restart
export XDG_CACHE_HOME=/run/otium-update
mkdir -p $dir
touch $dir/failed

choose() { # fetch the file and set $next_release and $next; false if there's nothing for us
  local file=$dir/release.json
  # Reason: no answer means no update tonight, and that's no failure
  for part in "" .sig; do curl -sS --fail --max-time 60 -o "$file$part" "$URL/release.json$part" || return 1; done
  [[ -s $dir/bucket ]] || shuf -i 0-99 -n 1 > $dir/bucket
  mapfile -t failed < $dir/failed
  read -r next_release next <<< "$(otium-update-choice "$file" "$TRUSTED" "$RELEASE" "$(cat $dir/bucket)" "${failed[@]}")"
  [[ -n ${next:-} ]]
}

boot_into() { # a system: what the next start uses
  nix-env -p $profile --set "$1"
  nix-env -p $profile --delete-generations +2 # it and the one before; "done" makes room with that
  "$1/bin/switch-to-configuration" boot
}

back_to() { # a system: like boot_into, and the release that didn't work is gone from the boot menu
  nix-env -p $profile --set "$1"
  # Reason: first, because writing the menu reads every release in it, and a broken one must not block the way back
  nix-env -p $profile --delete-generations +1
  "$1/bin/switch-to-configuration" boot
}

go_back() { # a system: restart into it; "begin" does the rest there
  back_to "$1"
  systemctl reboot
  sleep infinity # Reason: the front door waits for this command, and must stay closed
}

keep_copy() { # Reason: a broken app gives no new copy, so its last good one must not go with the update's
  [[ -e /var/lib/otium-copy || ! -e $copied/var/lib/otium-copy ]] || mv $copied/var/lib/otium-copy /var/lib/
}

give_up() { # no update tonight, because of $why: the home goes on as it was
  # Reason: first, because the boot menu can fail once more, and that must not keep the front door shut
  systemctl start --no-block caddy.service restic-backups-home.timer docker-openclaw.service
  keep_copy
  if [[ -e $trying ]]; then
    back_to "$running" || echo "the boot menu couldn't be put back" >&2
    rm $trying # Reason: otherwise no backup runs, and a later start could undo everything since tonight
  fi
  echo "no update: $why" | tee -a $dir/blocked >&2 # a line for each night
  if [[ $(wc -l < $dir/blocked) -ge 7 && ! -e $dir/blocked-told ]]; then
    notice "blocked-$RELEASE" \
      "Your home hasn't been able to update itself for 7 nights. Reason: $why. It keeps trying every night." \
      "Tu casa lleva 7 noches sin poder actualizarse. Motivo: $(in_spanish "$why"). Lo sigue intentando cada noche."
    touch $dir/blocked-told
  fi
}

# As the user it belongs to, because sign-up answers strangers and could have put anything in its folder
phones() { runuser -u signup -- python3 "$STORE" "$1" /var/lib/signup/signup.db; }

case $1 in
  download)
    choose || exit 0
    nix-store --realise "$next" --add-root $dir/next > /dev/null
    [[ $(cat "$next/etc/otium-release") == "$next_release" ]] || { echo "release $next_release says it's another one" >&2; rm $dir/next; exit 1; }
    ;;

  install)
    # Reason: ask again, because a bad release may have been stopped since the download
    if [[ -e $trying ]] || ! choose; then exit; fi
    # From here on there's a release for this home, so whatever stops it is something in the home
    trap give_up EXIT
    why="the new release couldn't be downloaded"
    [[ $(readlink -f $dir/next) == "$next" ]]
    why="its apps couldn't be checked"
    # Reason: with the patience a new release gets, or an app that's only slow would count as broken. Everything still
    # runs, so whatever can change in that time is asked after it
    rm -f $dir/waiting-for
    otium-update-apps "${apps[@]}" || [[ -s $dir/waiting-for ]]
    touch $dir/waiting-for
    printf '%s\n' "${apps[@]}" | { grep -vxFf $dir/waiting-for || true; } > $dir/worked
    # Reason: the new release loads its apps' images next to the old ones, and a full drive breaks every app
    why="less than 20 GB is free on its drive"
    [[ $(df --output=avail -B 1G / | tail -n 1) -ge 20 ]]

    why="the new release couldn't be prepared"
    # Nobody may write anything between the copy and the restart
    systemctl stop caddy.service restic-backups-home.timer restic-backups-home.service
    # Reason: a sign-out that's running ends first, and none starts until the restart. An attempt takes 4 minutes at most;
    # one that hangs can be cut off, because it repeats with the same passwords
    exec 9> /run/otium-sign-out.lock
    flock --timeout 300 9 || { systemctl stop sign-out.service; flock --timeout 60 9; }
    otium-copy for-update || { why="it couldn't copy: $(cat /var/lib/otium-copy/failed)"; exit 1; }
    rm -rf $copied
    mkdir -p $copied/var/lib
    # Reason: links, so scans and photos take no time and no space. These files are only ever replaced, never changed, but for
    # Immich's thumbnails and video copies: those it rewrites in place when it makes them again, and it can make them again
    cp -al "${PATHS[@]}" $copied/var/lib/
    # Reason: the databases in here are changed in place once they're put back, and OpenClaw opens none that's linked twice.
    # The next backup makes this folder again
    rm -rf /var/lib/otium-copy
    # Reason: but this folder's files are changed in place
    rm -rf $copied/var/lib/paperless/data
    cp -a /var/lib/paperless/data $copied/var/lib/paperless/
    rm -f $dir/waiting-for
    echo "$next_release $next $running" > $trying.tmp
    sync
    mv $trying.tmp $trying
    boot_into "$next"
    touch $dir/restarted
    sync
    trap - EXIT
    systemctl reboot
    sleep infinity # Reason: the lock lasts as long as this command
    ;;

  check)
    read -r _ _ old < $trying
    if ! { mapfile -t worked < $dir/worked && otium-update-apps "${always[@]}" "${worked[@]}"; }; then go_back "$old"; fi
    ;;

  done)
    read -r _ _ old < $trying
    # Reason: the last thing that can still go wrong. While it doesn't start, nothing came in that going back would lose
    if ! { systemctl start caddy.service || systemctl start caddy.service; }; then
      echo front-door > $dir/waiting-for
      go_back "$old"
    fi
    keep_copy
    rm $trying
    sync
    systemctl start --no-block encrypted-chats.service
    mapfile -t broken < <(printf '%s\n' "${apps[@]}" | grep -vxFf $dir/worked)
    rm -rf $copied $dir/restarted $dir/next $dir/worked $dir/blocked $dir/blocked-told
    report "$RELEASE" ok
    nix-store --gc > /dev/null 2>&1 || true # Reason: releases pile up otherwise, until there's no room for another

    lost_phone
    # The new release may have repaired these
    if otium-update-apps "${broken[@]}"; then exit; fi
    mapfile -t broken < $dir/waiting-for
    rm $dir/waiting-for
    for app in "${broken[@]}"; do report "$RELEASE" "still-$app"; done
    notice "still-broken-$RELEASE" \
      "Your home updated itself. This still isn't working, and it wasn't before the update either: $(join "${broken[@]}")." \
      "Tu casa se ha actualizado. Esto sigue sin funcionar, y tampoco funcionaba antes: $(in_spanish "$(join "${broken[@]}")")."
    ;;

  begin)
    read -r release new old < $trying
    if [[ $running == "$new" ]]; then touch $dir/restarted; sync; exit; fi
    # Reason: the limit is for a new release. Putting back can take longer, and after a restart it begins from the start
    limit=$(systemctl show -P Job boot-complete.target)
    [[ -z $limit ]] || systemctl cancel "$limit"
    # Reason: without that note no app ever ran in the new release. The data is as it was, and a power cut isn't the
    # release's fault, so it gets another try
    if [[ -e $dir/restarted ]]; then
      if phones all-signed-out; then touch $dir/signed-out; fi # before the data goes, and it outlives a power cut
      otium-put-back $copied
      if [[ -e $copied/var/lib/otium-copy/otium ]]; then
        rm -rf /var/lib/otium
        mv $copied/var/lib/otium-copy/otium /var/lib/otium
      fi
      # Reason: a phone that was signed out since the copy is lost, and going back must not let it in again
      if [[ -e $dir/signed-out ]] && ! phones all-signed-out; then phones sign-out || runuser -u signup -- touch /var/lib/signup/sign-out; fi
      grep -qx "$release" $dir/failed || echo "$release" >> $dir/failed
      touch $dir/tell
    fi
    back_to "$old"
    keep_copy
    sync
    rm -f $trying $dir/restarted $dir/signed-out
    rm -rf $copied $dir/next $dir/worked
    [[ -z $limit ]] || systemctl start --no-block systemd-bless-boot.service # it still has to be marked as good
    ;;

  tell)
    release=$(tail -n 1 $dir/failed)
    notice "update-$release" "An update didn't work. Everything is as it was." "Una actualización no ha funcionado. Todo sigue como estaba."
    rm $dir/tell
    report "$release" "$(head -n 1 $dir/waiting-for 2> /dev/null || echo start)"
    rm -f $dir/waiting-for
    lost_phone
    ;;
esac
