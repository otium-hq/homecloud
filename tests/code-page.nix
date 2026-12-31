# After a press of the power button, a device on the home's network gets a code at otium.local; a public address and
# the server's own containers never do, and neither does anyone before the press or after the time is up.
{ pkgs, lib, ... }:
let
  port = toString (import ../cfg.nix).signup.codePort;
  lan = import ./lan.nix { inherit pkgs; sites = [ "ntfy" "signup" ]; };
  # A second network that stands in for the internet: the server is .1, the stranger .2
  public = host: {
    virtualisation.vlans = [ 1 2 ];
    networking.interfaces.eth2 = {
      ipv4.addresses = [ { address = "203.0.113.${host}"; prefixLength = 24; } ];
      ipv6.addresses = [ { address = "2001:db8::${host}"; prefixLength = 64; } ];
    };
  };
in
{
  name = "code-page";
  nodes = lan.nodes // {
    home = {
      imports = [ lan.nodes.home ../server/code-page.nix (public "1") ];
      virtualisation = { memorySize = 2048; diskSize = 4096; };
      otium.lanInterface = "eth1";
      systemd.services.code-page.serviceConfig.RuntimeMaxSec = lib.mkForce 45; # ten minutes in a real home
    };
    phone = {
      imports = [ lan.nodes.phone ];
      services.avahi = { enable = true; nssmdns4 = true; };
    };
    stranger = public "2";
  };

  testScript = { nodes, ... }: ''
    CURL = "curl -sS --fail --max-time 4"
    PAGE = f"{CURL} http://otium.local:${port}/code"
    LAN = "${nodes.home.networking.primaryIPAddress}"

    start_all()
    home.wait_for_unit("signup.service")
    home.wait_for_unit("acpid.service")
    phone.wait_until_succeeds("getent hosts otium.local", timeout=60)

    with subtest("nothing answers before a press"):
        phone.fail(PAGE)

    with subtest("a press shows a code on the home's network, and the server stays on"):
        home.send_monitor_command("system_powerdown")
        phone.wait_until_succeeds(PAGE, timeout=20)
        phone.succeed(f"{CURL} http://{LAN}:${port}/")
        home.succeed("echo '{\"internet\": \"none\"}' > /run/otium/router.json") # what router/claim.sh leaves for it
        phone.succeed(f"{CURL} http://{LAN}:${port}/ | grep 'has no internet'")

    with subtest("a public address gets nothing, over IPv4 or IPv6"):
        stranger.succeed("ping -c1 203.0.113.1 && ping -c1 2001:db8::1")
        stranger.fail(f"{CURL} http://203.0.113.1:${port}/code")
        stranger.fail(f"{CURL} 'http://[2001:db8::1]:${port}/code'")

    with subtest("a private address on the wrong network gets nothing"):
        home.succeed("ip addr add 10.9.9.1/24 dev eth2")
        stranger.succeed("ip addr add 10.9.9.2/24 dev eth2 && ping -c1 10.9.9.1")
        stranger.fail(f"{CURL} http://10.9.9.1:${port}/code")

    with subtest("the server's own containers get nothing"):
        for address in [LAN, "172.17.0.1"]:
            home.fail(f"docker exec ntfy wget -T 4 -q -O - http://{address}:${port}/code")

    with subtest("it still answers the home, then stops by itself"):
        phone.succeed(PAGE)
        phone.wait_until_fails(PAGE, timeout=60)
        home.wait_until_fails("systemctl is-active code-page.service")

    with subtest("another press works again"):
        home.send_monitor_command("system_powerdown")
        phone.wait_until_succeeds(PAGE, timeout=20)
  '';
}
