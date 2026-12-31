# The home's backup, every hour, to where its owner chose; and its way back onto a new server. `otium-backup` sets it up.
# The photos go after it, into a backup of their own, and come back after it.
{ config, lib, pkgs, ... }:
let
  dir = "/var/lib/otium-backup";
  copy = pkgs.callPackage ./copy.nix { postgresql = config.services.postgresql.package; };
  restic = config.services.restic.backups.home.package;
  drive = pkgs.writeShellApplication {
    name = "otium-backup-drive";
    runtimeInputs = [ pkgs.coreutils pkgs.jq pkgs.util-linux ];
    text = builtins.readFile ./backup-drive.sh;
  };
  command = pkgs.writeShellApplication {
    name = "otium-backup";
    runtimeInputs = [ config.systemd.package drive pkgs.coreutils pkgs.curl pkgs.findutils pkgs.gnugrep pkgs.gnused pkgs.jq pkgs.openssl pkgs.util-linux restic ];
    runtimeEnv = { inherit (copy) VERSIONS; };
    text = builtins.readFile ./backup-why.sh + builtins.readFile ./backup-backblaze.sh + builtins.readFile ./backup.sh;
  };
  putBack = pkgs.callPackage ./put-back.nix { postgresql = config.services.postgresql.package; };
  restore = pkgs.writeShellApplication {
    name = "otium-restore";
    runtimeInputs = [ config.systemd.package pkgs.coreutils pkgs.gnugrep pkgs.gnused putBack restic ];
    text = builtins.readFile ./restore-files.sh + builtins.readFile ./restore.sh;
  };
  keep = [ "--group-by host" "--keep-hourly 24" "--keep-daily 30" "--keep-weekly 52" ];
  photos = pkgs.writeShellApplication {
    name = "otium-photo-backup";
    runtimeInputs = [ config.services.postgresql.package pkgs.coreutils pkgs.findutils pkgs.gnugrep pkgs.gnused pkgs.jq pkgs.util-linux restic ];
    text = "KEEP=(${toString keep})\n" + builtins.readFile ./backup-why.sh + builtins.readFile ./photo-backup.sh;
  };
  restorePhotos = pkgs.writeShellApplication {
    name = "otium-restore-photos";
    runtimeInputs = [ config.services.postgresql.package config.systemd.package pkgs.coreutils pkgs.diffutils pkgs.gnugrep pkgs.gnused pkgs.jq pkgs.util-linux putBack restic ];
    text = builtins.readFile ./backup-why.sh + builtins.readFile ./restore-files.sh + builtins.readFile ./restore-photos.sh;
  };
  # Reason: a unit has its own view of the mounts, and what one of its commands mounts there, the next doesn't see. So
  # these two act on the server's own
  onServer = "${pkgs.util-linux}/bin/nsenter --target 1 --mount ${lib.getExe drive}";
  toDrive = "${pkgs.gnugrep}/bin/grep -q ^RESTIC_REPOSITORY=/run/otium-drive"; # a sheet
  attachDrive = pkgs.writeShellScript "attach-backup-drive" "! ${toDrive} $1 || ${onServer} attach";
  attachPhotosDrive = pkgs.writeShellScript "attach-photos-drive" ''
    [[ ! -e ${dir}/photos-left ]] || exit 0
    why=$(${attachDrive} ${dir}/photos-coming 2>&1) || { echo "$why" > ${dir}/photos-problem; exit 1; }
  '';
in
{
  imports = [ ./owner-accounts.nix ./openclaw.nix ./signup.nix ];

  environment.systemPackages = [ command copy ];

  services.restic.backups.home = {
    environmentFile = "${dir}/sheet"; # where, its keys and the password
    # Reason: an app that gives no copy must not keep the others from being saved
    # Reason: a power cut while old copies are being deleted leaves a lock that would stop every backup after it
    backupPrepareCommand = "${lib.getExe command} mine || exit 1\n${lib.getExe copy} || true\n${lib.getExe restic} unlock";
    inherit (copy) paths exclude;
    timerConfig = { OnCalendar = "hourly"; RandomizedDelaySec = "10m"; Persistent = true; };
    pruneOpts = keep;
    createWrapper = false;
  };
  systemd.services.restic-backups-home = {
    # Reason: while a new release is on trial, the updater needs the last copy as it is
    unitConfig.ConditionPathExists = [ "${dir}/sheet" "!/var/lib/otium-update/trying" "!${dir}/drive-busy" ];
    onSuccess = [ "photo-backup.service" ]; # while that's still at it, this changes nothing
    serviceConfig = {
      ExecCondition = "${attachDrive} ${dir}/sheet"; # no drive, no backup, and that's no failure
      ExecStartPost = [
        "${lib.getExe command} worked"
        # Reason: a drive is fast, and can only be let go once both are done. -: the rest of the home is backed up either way
        "-${pkgs.writeShellScript "photos-to-drive" "! ${toDrive} ${dir}/sheet || exec ${lib.getExe photos}"}"
      ];
      ExecStopPost = [ "${lib.getExe command} ended" "${onServer} detach" ];
    };
  };
  systemd.services.photo-backup = {
    description = "Back up the photos";
    unitConfig.ConditionPathExists = [ "${dir}/sheet" "!/var/lib/otium-update/trying" "!${dir}/photos-coming" ];
    environment.RESTIC_CACHE_DIR = "/var/cache/restic-backups-home";
    serviceConfig = {
      Type = "oneshot";
      EnvironmentFile = "${dir}/sheet";
      ExecCondition = pkgs.writeShellScript "photos-not-to-drive" "! ${toDrive} ${dir}/sheet";
      ExecStart = lib.getExe photos;
      CacheDirectory = "restic-backups-home";
    };
  };
  # Reason: a power cut can leave this one file empty, and then restic refuses to start, for good. It makes a new one
  systemd.tmpfiles.rules = map (cache: "r! ${cache}/*/version") [ "/var/cache/restic-backups-home" "/var/cache/otium-restore" "/root/.cache/restic" ];

  # Plugging in the backup drive starts a backup; pulling it out stops one, which would otherwise keep trying for 15 minutes
  services.udev.extraRules = ''
    ACTION=="remove", SUBSYSTEM=="block", ENV{ID_BUS}=="usb", RUN+="${config.systemd.package}/bin/systemctl start --no-block backup-drive-gone.service"
    ACTION=="add", SUBSYSTEM=="block", ENV{ID_BUS}=="usb", ENV{ID_FS_USAGE}=="filesystem", TAG+="systemd", ENV{SYSTEMD_WANTS}+="restic-backups-home.service"
  '';

  systemd.services.backup-drive-gone = {
    description = "Stop what uses a drive that was pulled out";
    serviceConfig.Type = "oneshot";
    script = ''
      if ${lib.getExe drive} gone; then
        systemctl stop --no-block restic-backups-home.service
        systemctl try-restart --no-block restore-photos.service # it tries until the drive is back
      fi
    '';
  };

  systemd.services.backup-watch = {
    description = "Tell the owner when backups stop or the drive is nearly full";
    startAt = "hourly";
    unitConfig.ConditionPathExists = "/var/lib/otium/home.json";
    requires = [ "home-values.service" ];
    wants = [ "time-sync.target" ];
    # A wrong clock would make a good backup look old, and right after a start there's no chat to write to yet
    after = [ "home-values.service" "time-sync.target" "owner-accounts.service" ];
    path = [ (pkgs.callPackage ./matrix-account.nix { }) pkgs.jq ];
    serviceConfig = { Type = "oneshot"; EnvironmentFile = "/run/otium/home.env"; StateDirectory = "otium-backup"; StateDirectoryMode = "0700"; };
    script = builtins.readFile ./spanish.sh + builtins.readFile ./backup-watch.sh;
  };

  systemd.services.otium-restore = {
    description = "Bring a home back from its backup";
    wantedBy = [ "multi-user.target" ];
    unitConfig.ConditionPathExists = "${dir}/restoring";
    wants = [ "network-online.target" ];
    requires = [ "postgresql.target" ];
    after = [ "network-online.target" "postgresql.target" ];
    environment.RESTIC_CACHE_DIR = "/var/cache/otium-restore";
    serviceConfig = {
      Type = "oneshot";
      EnvironmentFile = "-${dir}/restoring"; # -: gone when it's done, and systemd reads it again at the end
      ExecStartPre = "${attachDrive} ${dir}/restoring";
      ExecStart = lib.getExe restore;
      ExecStopPost = [ "${lib.getExe command} ended" "${onServer} detach" ]; # notes why it stopped
      CacheDirectory = "otium-restore";
      Restart = "on-failure";
      RestartSec = 30;
    };
  };
  systemd.services.restore-photos = {
    description = "Bring the photos back from their backup";
    wantedBy = [ "multi-user.target" ];
    unitConfig.ConditionPathExists = "${dir}/photos-coming";
    wants = [ "network-online.target" ];
    requires = [ "home-values.service" "postgresql.target" ];
    after = [ "home-values.service" "network-online.target" "owner-accounts.service" "postgresql.target" ]; # the rest of the home first
    environment.RESTIC_CACHE_DIR = "/var/cache/otium-restore";
    serviceConfig = {
      Type = "exec"; # Reason: with oneshot, the server would count as still starting for days
      EnvironmentFile = "-${dir}/photos-coming"; # -: gone when it's done, like above
      ExecStartPre = attachPhotosDrive;
      ExecStart = lib.getExe restorePhotos;
      ExecStopPost = "${onServer} detach";
      CacheDirectory = "otium-restore";
      Restart = "on-failure";
      RestartSec = 30;
    };
  };
  systemd.services.docker-immich.unitConfig.ConditionPathExists = "!${dir}/photos-coming"; # Reason: it would start empty
}
