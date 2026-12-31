# Updates: the home gets new releases by itself, at night, and goes back if one doesn't work (update.sh). Only homes import
# this; the tower isn't updated this way.
{ config, lib, pkgs, ... }:
let
  cfg = config.otium.update;
  apps = import ../cfg.nix;
  postgresql = config.services.postgresql.package;
  copy = pkgs.callPackage ./copy.nix { inherit postgresql; };
  choice = pkgs.callPackage ./update-choice.nix { };
  matrixAccount = pkgs.callPackage ./matrix-account.nix { };
  trusted = pkgs.writeText "release-keys" (lib.concatMapStrings (key: "otium-release ${key}\n") cfg.releaseKeys);
  local = app: "http://127.0.0.1:${toString app.port}";
  bash = values: "(${lib.escapeShellArgs values})";
  check = pkgs.writeShellApplication {
    name = "otium-update-apps";
    runtimeInputs = [
      choice config.systemd.package pkgs.coreutils pkgs.curl pkgs.gnugrep pkgs.iproute2 pkgs.jq postgresql
    ];
    runtimeEnv = {
      CHAT = local apps.synapse;
      DOCUMENTS = local apps.paperless;
      CALENDAR = local apps.radicale;
      HEALTH = local apps.wger;
      PHOTOS = local apps.immich;
      VAULT = local apps.vaultwarden;
      NOTIFICATIONS = local apps.ntfy;
      AGENTS = local apps.openclaw;
      SIGN_UP = local apps.signup;
      RELEASE = config.otium.release;
      PATIENCE = cfg.patience;
      TRUSTED = trusted;
    };
    text = builtins.readFile ./update-apps.sh;
  };
  update = pkgs.writeShellApplication {
    name = "otium-update";
    runtimeInputs = [
      check choice config.nix.package config.systemd.package copy matrixAccount pkgs.coreutils pkgs.curl pkgs.gnugrep pkgs.gnused pkgs.jq
      pkgs.python3 pkgs.util-linux
      (pkgs.callPackage ./put-back.nix { inherit postgresql; })
    ];
    runtimeEnv = {
      URL = cfg.url;
      RELEASE = config.otium.release;
      REPORTS = lib.optionalString cfg.reports "yes";
      STORE = "${../signup}/store.py";
      TRUSTED = trusted;
    };
    text = "PATHS=${bash (copy.paths ++ copy.photos)}\n" + builtins.readFile ./spanish.sh + builtins.readFile ./update-tell.sh + builtins.readFile ./update.sh;
  };
  run = word: { Type = "oneshot"; ExecStart = "${lib.getExe update} ${word}"; };
  asHome = { EnvironmentFile = "/run/otium/home.env"; }; # for the chat's check, and messages to the owner
  onTrial = "/var/lib/otium-update/trying";
in
{
  imports = [ ./backup.nix ./sign-out.nix ];

  options.otium = {
    release = lib.mkOption { type = lib.types.ints.unsigned; default = 0; description = "This release's number. Each one we publish is higher."; };
    update = {
      url = lib.mkOption { type = lib.types.nullOr lib.types.str; default = null; description = "Where release.json and the Nix cache are. Without it a home never updates."; };
      # Reason: off until a real log line from the download server is proven to hold no address
      reports = lib.mkOption { type = lib.types.bool; default = false; description = "Tell us, without saying which home, whether a release worked."; };
      patience = lib.mkOption { type = lib.types.ints.positive; default = 1200; description = "Seconds the apps get to work, before the update and in the new release."; };
      startup = lib.mkOption { type = lib.types.ints.positive; default = 900; description = "Seconds a new release gets on top of that to start."; };
      cacheKeys = lib.mkOption { type = lib.types.listOf lib.types.str; default = [ ]; description = "Nix's public keys that may sign the software: ours and the spare."; };
      releaseKeys = lib.mkOption { type = lib.types.listOf lib.types.str; default = [ ]; description = "SSH public keys that may sign release.json: ours and the spare."; };
    };
  };

  config = lib.mkIf (cfg.url != null) {
    environment.etc."otium-release".text = toString config.otium.release;
    nix.settings = {
      substituters = lib.mkForce [ cfg.url ];
      trusted-public-keys = lib.mkForce cfg.cacheKeys;
      # Reason: otherwise a power cut soon after a download leaves empty files in a release that Nix believes is whole
      fsync-store-paths = true;
    };

    # Reason: a release that can't even start gets two tries, one more than a power cut needs; then the last good one starts
    boot.loader.systemd-boot.bootCounting = { enable = true; tries = 2; };
    # Reason: a service that hangs before update-check, like Postgres, would keep the front door shut for good, and the watchdog
    # only sees a server that hangs as a whole. Nothing waits for this target once a release is known to work
    systemd.targets.boot-complete.unitConfig = { JobTimeoutSec = cfg.patience + cfg.startup; JobTimeoutAction = "reboot"; };
    boot.kernelParams = [ "panic=10" ];
    systemd.settings.Manager.RuntimeWatchdogSec = "60s"; # a server that hangs starts again

    systemd.services = {
      update-download = {
        description = "Get the next release";
        startAt = "*-*-* 00/6:00:00";
        serviceConfig = run "download";
      };
      update-install = {
        description = "Restart into the next release";
        startAt = "*-*-* 03:00:00";
        unitConfig.ConditionPathExists = "!/var/lib/otium-backup/photos-coming"; # Immich is still off then (restore-photos.sh)
        serviceConfig = run "install" // asHome;
      };

      # Before any app: they all need home-values
      update-begin = {
        description = "Note that a new release runs, or undo it";
        requiredBy = [ "home-values.service" ];
        before = [ "home-values.service" ];
        requires = [ "postgresql.target" ];
        after = [ "postgresql.target" ];
        unitConfig.ConditionPathExists = onTrial;
        serviceConfig = run "begin" // { TimeoutStartSec = "infinity"; };
      };
      update-check = {
        description = "Check that the new release broke nothing";
        requiredBy = [ "boot-complete.target" ];
        before = [ "boot-complete.target" ];
        after = [ "home-values.service" ];
        unitConfig.ConditionPathExists = onTrial;
        serviceConfig = run "check" // asHome // { TimeoutStartSec = "infinity"; };
      };
      update-done = {
        description = "Keep the new release";
        wantedBy = [ "multi-user.target" ];
        requires = [ "update-check.service" ];
        after = [ "update-check.service" "systemd-bless-boot.service" "caddy.service" "network-online.target" ];
        wants = [ "network-online.target" ];
        unitConfig.ConditionPathExists = onTrial;
        serviceConfig = run "done" // asHome;
      };
      # Reason: until then nothing from outside may change a home that might still go back
      caddy.after = [ "update-check.service" ];

      update-tell = {
        description = "Tell the owner that an update didn't work";
        wantedBy = [ "multi-user.target" ];
        after = [ "owner-accounts.service" "sign-out-first.service" ];
        unitConfig.ConditionPathExists = "/var/lib/otium-update/tell";
        serviceConfig = run "tell" // asHome // { Restart = "on-failure"; RestartSec = 60; };
      };
    };
    # Reason: not later than 4:40, because a broken app adds 20 minutes before the restart, and a home must be done by 6
    systemd.timers.update-install.timerConfig.RandomizedDelaySec = "100m";
  };
}
