# What both router tests run on: a home server, a phone, the internet side, and OpenWrt routers in VMs of their own
{ pkgs, lib }:
let
  onLan = {
    networking.useDHCP = false; # or the test's own network card, eth0, becomes a second way out
    networking.interfaces.eth1 = { useDHCP = true; ipv4.addresses = lib.mkForce [ ]; };
    environment.systemPackages = [ pkgs.jq pkgs.openssh ];
  };
  # Awkward on purpose: these characters have to survive two shells and uci
  values = pkgs.runCommand "home.json" { nativeBuildInputs = [ pkgs.jq ]; } ''
    jq '.wifi_password = $wifi' --arg wifi "it's \"a\" \$HOME \\ pass" ${pkgs.callPackage ../tests/home.nix { }} > $out
  '';
  unpack = image: pkgs.runCommand "router.img" { } "gzip -dc ${image}/*-squashfs-combined.img.gz > $out || [ $? = 2 ]";
  qemu = mac: image: pkgs.writeShellScript "router-vm" (lib.concatStringsSep " " [
    "exec ${pkgs.qemu_test}/bin/qemu-system-x86_64 -machine accel=kvm -cpu max -m 384"
    "-drive file=${unpack image},format=raw,if=virtio,snapshot=on"
    ''-device virtio-net-pci,netdev=lan,mac=${mac}:01 -netdev vde,id=lan,sock="$QEMU_VDE_SOCKET_1"''
    ''-device virtio-net-pci,netdev=wan,mac=${mac}:02 -netdev vde,id=wan,sock="$QEMU_VDE_SOCKET_2"''
    ''"$@"''
  ]);
in
{
  inherit qemu;
  nodes = {
    server = {
      imports = [ onLan ../server/values.nix ../server/code-page.nix ./claim.nix ];
      systemd.tmpfiles.rules = [ "C /boot/otium-home.json 0600 - - - ${values}" ];
      otium = { lanInterface = "eth+"; router.enable = true; };
      systemd.timers.claim-router.timerConfig = { OnBootSec = lib.mkForce 5; OnUnitInactiveSec = lib.mkForce 5; AccuracySec = lib.mkForce "1s"; };
      networking.firewall.allowedTCPPorts = [ 80 443 8788 ];
      systemd.services = lib.genAttrs [ "web-80" "web-443" "web-8788" ] (name: {
        wantedBy = [ "multi-user.target" ];
        serviceConfig.ExecStart = "${pkgs.python3}/bin/python -m http.server --directory /var/empty ${lib.removePrefix "web-" name}";
      });
    };
    phone = onLan;
    # The internet side: hands the router its public address
    stranger = {
      virtualisation.vlans = [ 2 ];
      networking.interfaces.eth1.ipv4.addresses = lib.mkForce [ { address = "203.0.113.1"; prefixLength = 24; } ];
      networking.firewall.enable = false;
      services.dnsmasq = { enable = true; settings = { interface = "eth1"; port = 0; dhcp-range = "203.0.113.50,203.0.113.60,1h"; dhcp-host = "52:54:00:aa:00:02,203.0.113.50"; dhcp-ignore-clid = true; }; };
    };
  };
}
