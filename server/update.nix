# Updates: the home gets new releases by itself, at night, and goes back if one doesn't work (update.sh). Only homes import
# this; the tower isn't updated this way.
{ config, lib, pkgs, ... }:
let
  cfg = config.otium.update;
  apps = import ../cfg.nix;
  postgresql = config.services.postgresql.package;
  copy = pkgs.callPackage ./copy.nix { inherit postgresql; };
  bash = values: "(${lib.escapeShellArgs values})";
  check = pkgs.writeShellApplication {
    name = "otium-update-apps";
    runtimeInputs = [ config.systemd.package pkgs.coreutils pkgs.curl ];
    text = "declare -A URLS=([ntfy]=${toString apps.ntfy.port}/v1/health [openclaw]=${toString apps.openclaw.port}/readyz)\n" + builtins.readFile ./update-apps.sh;
  };
  update = pkgs.writeShellApplication {
    name = "otium-update";
    runtimeInputs = [
      check config.nix.package config.systemd.package copy pkgs.coreutils pkgs.curl pkgs.gnugrep pkgs.jq
      (pkgs.callPackage ./matrix-account.nix { }) (pkgs.callPackage ./put-back.nix { inherit postgresql; }) (pkgs.callPackage ./update-choice.nix { })
    ];
    runtimeEnv = {
      URL = cfg.url;
      RELEASE = config.otium.release;
      PATIENCE = cfg.patience;
      REPORTS = lib.optionalString cfg.reports "yes";
      TRUSTED = pkgs.writeText "release-keys" (lib.concatMapStrings (key: "otium-release ${key}\n") cfg.releaseKeys);
    };
    text = "PATHS=${bash copy.paths}\n" + builtins.readFile ./update.sh;
  };
  run = word: { Type = "oneshot"; ExecStart = "${lib.getExe update} ${word}"; };
  onTrial = "/var/lib/otium-update/trying";
in
{
  imports = [ ./backup.nix ];

  options.otium = {
    release = lib.mkOption { type = lib.types.ints.unsigned; default = 0; description = "This release's number. Each one we publish is higher."; };
    update = {
      url = lib.mkOption { type = lib.types.nullOr lib.types.str; default = null; description = "Where release.json and the Nix cache are. Without it a home never updates."; };
      # Reason: off until a real log line from the download server is proven to hold no address
      reports = lib.mkOption { type = lib.types.bool; default = false; description = "Tell us, without saying which home, whether a release worked."; };
      patience = lib.mkOption { type = lib.types.ints.positive; default = 1200; description = "Seconds the apps get to work in a new release."; };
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
        serviceConfig = run "install" // { EnvironmentFile = "/run/otium/home.env"; }; # to tell the owner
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
        description = "Check that every app works in the new release";
        requiredBy = [ "boot-complete.target" ];
        before = [ "boot-complete.target" ];
        after = [ "home-values.service" ];
        unitConfig.ConditionPathExists = onTrial;
        serviceConfig = run "check" // { TimeoutStartSec = "infinity"; };
      };
      update-done = {
        description = "Keep the new release";
        wantedBy = [ "multi-user.target" ];
        requires = [ "update-check.service" ];
        after = [ "update-check.service" "systemd-bless-boot.service" "network-online.target" ];
        wants = [ "network-online.target" ];
        unitConfig.ConditionPathExists = onTrial;
        serviceConfig = run "done";
      };
      # Reason: until then nothing from outside may change a home that might still go back
      caddy.after = [ "update-done.service" ];

      update-tell = {
        description = "Tell the owner that an update didn't work";
        wantedBy = [ "multi-user.target" ];
        after = [ "owner-accounts.service" ];
        unitConfig.ConditionPathExists = "/var/lib/otium-update/tell";
        serviceConfig = run "tell" // { EnvironmentFile = "/run/otium/home.env"; Restart = "on-failure"; RestartSec = 60; };
      };
    };
    systemd.timers.update-install.timerConfig.RandomizedDelaySec = "2h";
  };
}
