# The home server sets up a fresh OpenWrt router, again after a reset, and never signs in to a router that isn't ours.
# The routers run in their own VMs, from the same files as the real images.
images:
{ pkgs, lib, ... }:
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
    "exec ${pkgs.qemu_test}/bin/qemu-system-x86_64 -machine accel=kvm -cpu max -m 256"
    "-drive file=${unpack image},format=raw,if=virtio,snapshot=on"
    ''-device virtio-net-pci,netdev=lan,mac=${mac}:01 -netdev vde,id=lan,sock="$QEMU_VDE_SOCKET_1"''
    ''-device virtio-net-pci,netdev=wan,mac=${mac}:02 -netdev vde,id=wan,sock="$QEMU_VDE_SOCKET_2"''
    ''"$@"''
  ]);
in
{
  name = "router";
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

  testScript = ''
    SSH = "ssh -F /dev/null -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=3"
    OURS = "192.168.73.1"
    THEIRS = "192.168.1.1"
    CURL = "curl -sS -o /dev/null --max-time 4"


    def open_door(address: str, command: str) -> str:
        return f"{SSH} -o PubkeyAuthentication=no root@{address} {command!r}"


    def on_router(command: str) -> str:
        return server.succeed(f"{SSH} -i /root/key root@{OURS} {command!r}").strip()


    def uci(name: str) -> str:
        return on_router(f"uci -q get {name}")


    def wait_for_claim() -> None:
        server.wait_until_succeeds(f"{SSH} -o PreferredAuthentications=publickey -i /root/key root@{OURS} 'uci get system.@system[0].otium_claimed'", timeout=120)
        phone.wait_until_fails(open_door(OURS, "true"), timeout=30)


    def wait_for_line(state: str) -> None:
        server.wait_until_succeeds(f"grep '\"{state}\"' /run/otium/router.json", timeout=60)


    foreign = create_machine("${qemu "52:54:00:bb:00" images.foreign}", name="foreign")
    ours = create_machine("${qemu "52:54:00:aa:00" images.virtual}", name="ours")

    # Reason: the driver stops only the machines on its own list, and a leftover one keeps the whole build waiting
    driver.machines_qemu += [foreign, ours]

    stranger.start()
    foreign.start()
    phone.start()
    phone.wait_until_succeeds(open_door(THEIRS, "true"), timeout=120)

    with subtest("someone else's router sees no sign-in, though its door is open"):
        count = "nft add table inet t; nft add chain inet t c \"{ type filter hook input priority -300; }\"; "
        for port in [22, 80]:
            count += f"nft add rule inet t c ether saddr 52:54:00:12:01:02 tcp dport {port} tcp flags syn counter; "
        phone.succeed(open_door(THEIRS, count))
        server.start()
        server.wait_for_unit("multi-user.target")
        server.succeed("cat /sys/class/net/eth1/address | grep 52:54:00:12:01:02")
        server.succeed("jq -r .router_ssh_key /var/lib/otium/home.json > /root/key && chmod 600 /root/key")

        def seen(port: int) -> int:
            return int(phone.succeed(open_door(THEIRS, "nft list table inet t") + f" | sed -n 's/.*dport {port} .*packets \\([0-9]*\\).*/\\1/p'"))

        retry(lambda _: seen(80) >= 3, timeout_seconds=90)
        assert seen(22) == 0
        assert server.execute("systemctl is-failed claim-router.service")[0] != 0

    with subtest("switched off, it doesn't even look"):
        server.succeed("systemctl stop claim-router.timer claim-router.service")
        before = seen(80)
        server.sleep(15)
        assert seen(80) == before

    foreign.crash()
    ours.start(allow_reboot=True)  # the reset below restarts it
    phone.succeed("systemctl restart dhcpcd")
    phone.wait_until_succeeds(open_door(OURS, "uci get wireless.radio1"), timeout=120)

    with subtest("a fresh router has its Wi-Fi off and says what it is"):
        assert phone.succeed(open_door(OURS, "uci get wireless.default_radio0.disabled")).strip() == "1"
        phone.succeed(f"curl -sf http://{OURS}/otium-router.json | grep otium-router")
        # Reason: a simulated radio has every band, and both come up as 6 GHz
        phone.succeed(open_door(OURS, "uci set wireless.radio1.band=2g; uci set wireless.radio1.channel=1; uci set wireless.radio1.htmode=HE20; uci commit wireless"))

    with subtest("the home server claims it"):
        server.succeed("systemctl restart dhcpcd && systemctl start claim-router.timer")
        wait_for_claim()

    with subtest("Wi-Fi is on, with the home's name and password"):
        for radio, encryption in [("radio0", "sae"), ("radio1", "sae-mixed")]:
            assert uci(f"wireless.default_{radio}.ssid") == "OTIUM-7K2M"
            assert uci(f"wireless.default_{radio}.key") == "it's \"a\" $HOME \\ pass"
            assert uci(f"wireless.default_{radio}.encryption") == encryption
            assert uci(f"wireless.default_{radio}.disabled") == "0"
            assert uci(f"wireless.{radio}.country") == "US"
        server.wait_until_succeeds(f"{SSH} -i /root/key root@{OURS} 'iw dev | grep OTIUM-7K2M'", timeout=60)

    with subtest("the web page needs the password now"):
        login = f"curl -s -o /dev/null -w '%{{http_code}}' -d luci_username=root --data-urlencode luci_password@- http://{OURS}/cgi-bin/luci/"
        assert phone.succeed(f"printf %s \"\" | {login}") == "403"
        password = server.succeed("cat /var/lib/otium/router-password").strip()
        assert phone.succeed(f"printf %s '{password}' | {login}") == "302"
        assert server.succeed("stat -c %a /var/lib/otium/router-password").strip() == "600"

    with subtest("the internet reaches 80 and 443 on the server, and nothing else"):
        # Reason: the router has a web page of its own on 80, so the answer has to be the server's
        stranger.wait_until_succeeds("curl -s --max-time 4 http://203.0.113.50/ | grep 'Directory listing'", timeout=60)
        connect = "timeout 4 bash -c '</dev/tcp/203.0.113.50/{}'"
        stranger.succeed(connect.format(443))
        for port in [22, 53, 8788]:
            stranger.fail(connect.format(port))
        phone.succeed(f"{CURL} http://{uci('dhcp.otium_server.ip')}:8788/")

    with subtest("a phone at home reaches the home by its public address too"):
        phone.wait_until_succeeds("curl -s --max-time 4 http://203.0.113.50/ | grep 'Directory listing'", timeout=30)

    with subtest("a password the owner changes stays, a broken forward is repaired"):
        # The way a cut-off run leaves it: the wrong forward in use, the right one written but never committed
        right = uci("firewall.otium_80.dest_ip")
        on_router("uci set wireless.default_radio1.key=changed-by-owner; uci set firewall.otium_80.dest_ip=192.168.73.9; uci commit")
        on_router(f"/etc/init.d/firewall reload; uci set firewall.otium_80.dest_ip={right}")
        stranger.wait_until_succeeds(f"{CURL} http://203.0.113.50/", timeout=30)
        assert uci("wireless.default_radio1.key") == "changed-by-owner"

    with subtest("the server knows how the internet line is doing"):
        wait_for_line("public")
        on_router("ifdown wan")
        wait_for_line("none")

    def provider(unit: str, address: str, lease: str) -> None:
        """Another provider on the internet side: the router's next address comes from this one"""
        stranger.succeed(f"ip addr add {address} dev eth1")
        stranger.succeed(
            f"systemd-run --unit={unit} ${pkgs.dnsmasq}/bin/dnsmasq -k --conf-file=/dev/null --port=0 --interface=eth1 "
            f"--dhcp-leasefile=/run/{unit}.leases --dhcp-ignore-clid --dhcp-range={lease},{lease},1h"
        )
        stranger.wait_until_succeeds(f"journalctl -u {unit} | grep 'IP range'", timeout=10)

    # A provider's box in front, the usual case with AT&T and Xfinity: the router gets a private address
    stranger.succeed("systemctl stop dnsmasq")
    provider("box", "192.168.1.1/24", "192.168.1.50")
    stranger.succeed("systemd-run --unit=page ${pkgs.python3}/bin/python -m http.server --directory /var/empty 80")

    with subtest("after a reset it's claimed again, also behind a provider's box"):
        on_router("firstboot -y; sync; (sleep 1; reboot) >/dev/null 2>&1 &")
        phone.wait_until_fails(f"ping -c1 -W1 {OURS}", timeout=60)
        wait_for_claim()
        assert uci("wireless.default_radio0.key") == "it's \"a\" $HOME \\ pass"
        wait_for_line("private")
        server.succeed(f"{CURL} http://203.0.113.1/")  # the way out, which the relay takes too
        stranger.wait_until_succeeds(f"{CURL} http://192.168.1.50/", timeout=60)

    with subtest("a provider that shares its address is told apart"):
        stranger.succeed("systemctl stop box")
        provider("shared", "100.64.0.1/10", "100.64.0.50")
        on_router("ifdown wan; ifup wan")
        wait_for_line("shared")

    with subtest("a router that stops answering leaves no old answer behind"):
        ours.crash()
        server.wait_until_succeeds("test ! -e /run/otium/router.json", timeout=60)
  '';
}
