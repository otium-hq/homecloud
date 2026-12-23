# The home server's disk: nixpkgs' raw image, a full NixOS install, so a home can update and roll back.
# Its root partition grows to fill the drive on first boot. Only homes import this; the tower has its own disks.
{ modulesPath, ... }:
{
  imports = [ "${modulesPath}/virtualisation/disk-image.nix" ];
  image.format = "raw";
  networking.hostName = "homecloud";
  system.stateVersion = "26.11";
}
