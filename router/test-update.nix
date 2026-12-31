# The home server puts a new image on its router. A bad one, or a server that's gone, and the router is back on the old one by itself.
# Not proven here: a power cut while writing. That's up to the boot loader, and a virtual router has another one.
images:
{ pkgs, lib, ... }:
let
  home = import ./test-home.nix { inherit pkgs lib; };
  file = image: "${image}/openwrt-25.12.7-x86-64-generic-squashfs-combined.img.gz";
in
{
  name = "router-update";
  nodes = home.nodes // {
    server = {
      imports = [ home.nodes.server ];
      otium.router = { images = "/root/images.json"; patience = 80; outside = "http://outside.example.org/"; };
      systemd.tmpfiles.rules = [ "f /root/images.json 0644 root root - {}" ]; # nothing published yet
    };
    # Also the provider's DNS, and a page to open
    stranger = {
      imports = [ home.nodes.stranger ];
      # Reason: without local, it passes the IPv6 question on to a DNS server that isn't there, and every lookup takes 10 seconds
      services.dnsmasq.settings = { port = lib.mkForce 53; address = "/outside.example.org/203.0.113.1"; local = "/outside.example.org/"; };
      systemd.services.page = { wantedBy = [ "multi-user.target" ]; serviceConfig.ExecStart = "${pkgs.python3}/bin/python -m http.server --directory /var/empty 80"; };
    };
  };

  testScript = ''
    import json

    SSH = "ssh -F /dev/null -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=3"
    OURS = "192.168.73.1"
    BUILD = f"curl -sf --max-time 3 http://{OURS}/otium-router.json | jq -e .build"
    UPDATES = "/var/lib/otium/router-update.json"


    def on_router(command: str) -> str:
        return server.succeed(f"{SSH} -i /root/key root@{OURS} {command!r}", timeout=60).strip()


    def publish(image: str) -> None:
        """The home's release brings this image as number 2, and nobody has tried it yet"""
        server.succeed(f"echo '{json.dumps({'virtual': {'1': '${file images.virtual}', '2': image}})}' > /root/images.json; rm -f {UPDATES}")


    def ended() -> str:
        """How the last update went, for whoever tells the owner"""
        return json.loads(server.succeed(f"cat {UPDATES}"))["last"]["ended"]


    def newer() -> bool:
        """Is there an image to put on, for whoever asks before starting"""
        # Reason: reset-failed, because systemd refuses the sixth start within 10 seconds
        server.succeed("systemctl reset-failed claim-router", "systemctl start claim-router")
        return json.loads(server.succeed("cat /run/otium/router.json"))["update"]


    def other_sysupgrade(line: str) -> None:
        """The router's own, with this line first"""
        server.succeed(f"printf '%s\\n' '#!/bin/sh' '{line}' 'exec /sbin/real \"$@\"' | {SSH} -i /root/key root@{OURS} 'mv /sbin/sysupgrade /sbin/real; cat > /sbin/sysupgrade; chmod +x /sbin/sysupgrade'")


    def same_as_before() -> None:
        """Back on the old image: on the air, the owner's own password, nothing left behind"""
        phone.wait_until_succeeds(f"{BUILD} | grep -x 1", timeout=150)
        server.wait_until_succeeds(f"{SSH} -i /root/key root@{OURS} 'iw dev | grep \"ssid OTIUM\"'", timeout=60)
        assert on_router("uci get wireless.default_radio1.key") == "changed-by-owner"
        on_router("[ ! -e /etc/otium-update ]")


    def internet_is_back() -> None:
        stranger.succeed("systemctl start page")
        server.wait_until_succeeds("curl -sf --max-time 3 http://outside.example.org/", timeout=60)


    ours = create_machine("${home.qemu "52:54:00:aa:00" images.virtual}", name="ours")
    # Reason: the driver stops only the machines on its own list, and a leftover one keeps the whole build waiting
    driver.machines_qemu += [ours]

    ours.start(allow_reboot=True)
    stranger.start()
    phone.start()
    # Reason: a simulated radio has every band, and both come up as 6 GHz, which can't start
    # And its DNS doesn't trust an answer from the addresses this test has as its internet
    phone.wait_until_succeeds(f"{SSH} root@{OURS} 'uci set dhcp.@dnsmasq[0].rebind_protection=0; uci commit dhcp; /etc/init.d/dnsmasq restart; uci set wireless.radio1.band=2g; uci set wireless.radio1.channel=1; uci set wireless.radio1.htmode=HE20; uci commit wireless'", timeout=120)
    server.start()
    server.wait_until_succeeds("grep public /run/otium/router.json", timeout=120)
    server.succeed("jq -r .router_ssh_key /var/lib/otium/home.json > /root/key && chmod 600 /root/key")
    on_router("uci set wireless.default_radio1.key=changed-by-owner; uci commit wireless; wifi reload")
    same_as_before()

    with subtest("no internet beforehand: not tonight"):
        publish("${file images.virtual-next}")
        stranger.succeed("systemctl stop page")
        server.succeed("systemctl start update-router", "journalctl -u update-router | grep 'not tonight'")
        assert phone.succeed(BUILD).strip() == "1"
        assert (ended(), newer()) == ("no internet", True)
        internet_is_back()

    for place, folder in [("flash", "/overlay"), ("memory", "/tmp")]:
        with subtest(f"no room in the router's {place}: nothing changes, and nothing is left behind"):
            publish("${file images.virtual-next}")
            free = int(on_router(f"df -k {folder} | tail -n 1").split()[3])
            filler = "/root/filler" if folder == "/overlay" else "/tmp/filler"
            on_router(f"dd if=/dev/zero of={filler} bs=1M count={free // 1024 - 6} 2>/dev/null")
            server.fail("systemctl start update-router")
            on_router("[ ! -e /etc/otium-update ] && [ ! -e /tmp/new ]")
            on_router("dd if=/dev/zero of=/etc/config/an-owners-setting bs=1M count=2 2>/dev/null && rm /etc/config/an-owners-setting")
            on_router(f"rm {filler}")
            assert ended() == "not ready"
            assert "tries" not in json.loads(server.succeed(f"cat {UPDATES}"))

    with subtest("the router refuses to write: nothing is left behind either"):
        publish("${file images.virtual-next}")
        # Out of sight for a while, as after a broken connection. It may still want the image, so that has to stay
        other_sysupgrade("[ \"$1\" != /tmp/new ] || { (sleep 80; [ ! -e /tmp/new ] || touch /tmp/kept) > /dev/null 2>&1 & exit 1; }")
        server.fail("systemctl start update-router")
        on_router("[ -e /tmp/kept ]")
        on_router("[ ! -e /etc/otium-update ] && [ ! -e /tmp/new ] && mv /sbin/real /sbin/sysupgrade")
        assert ended() == "not ready"

    for image, fault in [
        ("${file images.virtual-no-wifi}", "has no Wi-Fi"),
        ("${file images.virtual-silent}", "never answers"),
        ("${file images.virtual-restarts}", "keeps restarting"),
    ]:
        with subtest(f"an image that {fault}: the router goes back by itself"):
            publish(image)
            server.fail("systemctl start update-router")
            same_as_before()
            assert ended() == "went back"

    with subtest("a good image, but the server is off: the router goes back too"):
        publish("${file images.virtual-next}")
        server.succeed("systemctl start --no-block update-router")
        phone.wait_until_succeeds(f"{BUILD} | grep -x 2", timeout=120)
        assert ended() == "trying"
        server.crash()
        phone.wait_until_succeeds(f"{BUILD} | grep -x 1", timeout=150)
        server.start()
        server.wait_until_succeeds("grep public /run/otium/router.json", timeout=120)
        same_as_before()
        assert newer()  # looks at the router again, and so finds out how it ended
        assert ended() == "went back"

    with subtest("the settings get lost on the way: never called good, and the server's copy brings them back"):
        publish("${file images.virtual-next}")
        # What OpenWrt does when they don't fit into the flash: it goes on without them
        other_sysupgrade("[ \"$1\" != /tmp/new ] || set -- -n /tmp/new")
        server.fail("systemctl start update-router")
        assert ended() == "settings lost"
        server.succeed("[ $(stat -c %a /var/lib/otium/router-settings.tgz) = 600 ]")
        server.succeed(f"{SSH} -i /root/key root@{OURS} 'cat > /tmp/old' < ${file images.virtual}", f"{SSH} -i /root/key root@{OURS} 'cat > /tmp/settings.tgz' < /var/lib/otium/router-settings.tgz")
        server.execute(f"{SSH} -i /root/key root@{OURS} 'sysupgrade -f /tmp/settings.tgz /tmp/old'")
        same_as_before()

    with subtest("a good image, but the provider fails just then: back, and the next night it stays"):
        publish("${file images.virtual-next}")
        server.succeed("systemctl start --no-block update-router")
        phone.wait_until_succeeds(f"{BUILD} | grep -x 2", timeout=120)
        stranger.succeed("systemctl stop page")
        same_as_before()
        server.wait_until_succeeds("systemctl is-failed update-router", timeout=60)
        internet_is_back()
        server.succeed("systemctl start update-router")
        print(server.succeed("journalctl -u update-router | grep 'is good'"))
        server.sleep(60)  # past the time the router would have gone back
        assert phone.succeed(BUILD).strip() == "2"
        assert on_router("uci get wireless.default_radio1.key") == "changed-by-owner"
        on_router("[ ! -e /etc/otium-update/old ] && [ ! -e /etc/otium-update/settings.tgz ]")
        assert (ended(), newer()) == ("updated", False)
        # The server went off between confirming and writing that down
        server.succeed(f"sed -i 's/updated/trying/' {UPDATES}")
        assert (newer(), ended()) == (False, "updated")

    with subtest("after two tries it leaves an image alone"):
        server.succeed("""echo '{"virtual": {"2": "/none", "3": "/none"}}' > /root/images.json""")
        assert newer()
        server.succeed(f"echo '{{\"tries\": {{\"3\": 2}}}}' > {UPDATES}", "systemctl start update-router")
        assert not newer()
'';
}
