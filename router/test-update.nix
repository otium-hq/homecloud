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
    TRIES = "/var/lib/otium/router-update.json"


    def on_router(command: str) -> str:
        return server.succeed(f"{SSH} -i /root/key root@{OURS} {command!r}").strip()


    def publish(image: str) -> None:
        """The home's release brings this image as number 2, and nobody has tried it yet"""
        server.succeed(f"echo '{json.dumps({'virtual': {'1': '${file images.virtual}', '2': image}})}' > /root/images.json; rm -f {TRIES}")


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
        internet_is_back()

    for image, fault in [
        ("${file images.virtual-no-wifi}", "has no Wi-Fi"),
        ("${file images.virtual-silent}", "never answers"),
        ("${file images.virtual-restarts}", "keeps restarting"),
    ]:
        with subtest(f"an image that {fault}: the router goes back by itself"):
            publish(image)
            server.fail("systemctl start update-router")
            same_as_before()

    with subtest("a good image, but the server is off: the router goes back too"):
        publish("${file images.virtual-next}")
        server.succeed("systemctl start --no-block update-router")
        phone.wait_until_succeeds(f"{BUILD} | grep -x 2", timeout=120)
        server.crash()
        phone.wait_until_succeeds(f"{BUILD} | grep -x 1", timeout=150)
        server.start()
        server.wait_until_succeeds("grep public /run/otium/router.json", timeout=120)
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
        on_router("[ ! -e /etc/otium-update ]")

    with subtest("after two tries it leaves an image alone"):
        server.succeed("""echo '{"virtual": {"2": "/none", "3": "/none"}}' > /root/images.json""", f"echo '{{\"3\": 2}}' > {TRIES}", "systemctl start update-router")
'';
}
