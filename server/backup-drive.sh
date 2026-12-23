# otium-backup-drive attach [new]  mount the plugged-in drive that holds a backup; new: the only drive there is, for a first
#                                  one. Exit 1: there's none. Any disk format this server can write is fine; it formats nothing
# otium-backup-drive detach        unmount it, so it can be unplugged
# otium-backup-drive gone          exit 0 if it was pulled out while mounted
at=/run/otium-drive

partitions() { # with a file system, on a USB disk
  lsblk -Jpo NAME,TRAN,FSTYPE,TYPE \
    | jq -r '.blockdevices[] | select(.tran == "usb") | (., .children[]?) | select(.fstype != null) | .name'
}

case $1 in
  attach)
    mkdir -p $at
    mountpoint -q $at && umount -l $at
    mapfile -t found < <(partitions)
    if [[ ${2:-} == new ]]; then
      [[ ${#found[@]} -le 1 ]] || { echo "more than one drive is plugged in" >&2; exit 1; }
    fi
    for partition in "${found[@]}"; do
      mount -o noatime,nosuid,nodev,noexec "$partition" $at 2> /dev/null || continue
      [[ -e $at/otium-backup || ${2:-} == new ]] && exit
      umount $at
    done
    echo "no backup drive is plugged in, or this server can't read it" >&2
    exit 1
    ;;
  detach)
    # Reason: lazily, because a drive that was pulled out can't be unmounted the normal way
    if mountpoint -q $at; then sync -f $at || true; umount $at || umount -l $at; fi
    ;;
  gone) mountpoint -q $at && [[ ! -b $(findmnt -no SOURCE $at) ]] ;;
esac
