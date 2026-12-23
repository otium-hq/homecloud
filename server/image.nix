# The home server's disk: nixpkgs' raw image, a full NixOS install, so a home can update and roll back.
# Its root partition grows to fill the drive on first boot. Only homes import this; the tower has its own disks.
{ config, lib, modulesPath, pkgs, ... }:
{
  imports = [ "${modulesPath}/virtualisation/disk-image.nix" ];
  image.format = "raw";
  # Reason: disk-image.nix's own call, plus bootSize, which it has no option for. A shipped home can't grow its
  # boot partition, and each kernel with its initrd takes about 42M
  system.build.image = lib.mkForce (import "${modulesPath}/../lib/make-disk-image.nix" {
    inherit lib config pkgs;
    inherit (config.virtualisation) diskSize;
    inherit (config.image) baseName format;
    partitionTableType = "efi";
    bootSize = "1G";
  });
  # Reason: each generation kept can add its own kernel and initrd to the boot partition
  boot.loader.systemd-boot.configurationLimit = 5;
  # Reason: the home server is a Framework Desktop (Ryzen AI Max 300); its Ethernet, GPU and Wi-Fi load firmware
  hardware.enableRedistributableFirmware = true;
  hardware.cpu.amd.updateMicrocode = true;
  # Reason: FAT keeps no owners or modes, and the flashed secrets land here
  fileSystems."/boot".options = [ "umask=0077" ];
  # Reason: Docker keeps every old version of an app. A rollback doesn't need them: each generation has its images
  # in the Nix store and loads them when a container starts
  virtualisation.docker.autoPrune = { enable = true; flags = [ "--all" ]; };
  networking.hostName = "homecloud";
  otium.lanInterface = "en+"; # the wired port, whatever slot it sits in
  system.stateVersion = "26.11";
}
