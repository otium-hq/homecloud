# The owner takes over Mercury's browser on a phone: the password once, then it opens by itself, also when OpenClaw forgot
# the phone. A lost phone is out, even with the page still open.
{ pkgs, lib, ... }:
let
  cfg = import ../cfg.nix;
  lan = import ./lan.nix { inherit pkgs; sites = [ "openclaw" ]; };
  python = pkgs.python3.withPackages (packages: [ packages.playwright ]);
in
{
  name = "browser-page";
  nodes = lan.nodes // {
    home = { nodes, ... }: {
      imports = [ lan.nodes.home ../server/owner-pages.nix ../server/sign-out.nix ];
      otium.openclaw.settings.browser.ssrfPolicy.allowedHostnames = [ nodes.phone.networking.primaryIPAddress ]; # the only website there is
      virtualisation = { memorySize = 6144; cores = 4; diskSize = 30720; };
    };
    phone = {
      imports = [ lan.nodes.phone ];
      networking.firewall.allowedTCPPorts = [ 9002 ];
      systemd.services.shop = { wantedBy = [ "multi-user.target" ]; serviceConfig.ExecStart = "${pkgs.nodejs}/bin/node ${./shop.mjs}"; };
      virtualisation = { memorySize = 3072; cores = 4; };
      environment.variables.PLAYWRIGHT_BROWSERS_PATH = "${pkgs.playwright-driver.browsers-chromium}";
      fonts.enableDefaultPackages = true;
      environment.systemPackages = [ pkgs.nssTools ];
    };
  };

  # When this fails with "The browser isn't running": OpenClaw's page asks for the open tabs once and gives up after 300 ms, so
  # one slow answer beside it is enough. Those come at the first opening after a start, and browser-door.mjs gets them over with
  # beforehand. Twelve starts, half without that, never showed the error, so it's a likely cause and not a proven one
  testScript = { nodes, ... }: ''
    import json

    OPENCLAW = "docker exec openclaw node dist/index.js"
    READY = "curl -sf http://127.0.0.1:${toString cfg.openclaw.port}/readyz"
    SHOP = "http://${nodes.phone.networking.primaryIPAddress}:9002/"

    def owner(step: str) -> list[float]:
        try:
            return [float(line) for line in phone.succeed(f"${lib.getExe python} ${./take-control.py} {step} 2>/tmp/browser.log", timeout=900).split()]
        finally:
            phone.execute("tail -40 /tmp/browser.log >&2")

    def devices() -> list[dict]:
        return json.loads(home.succeed(f"{OPENCLAW} devices list --json"))["paired"]

    start_all()
    ${lan.ca}
    phone.succeed("mkdir -p ~/.pki/nssdb && certutil -d sql:$HOME/.pki/nssdb -N --empty-password && certutil -d sql:$HOME/.pki/nssdb -A -t C,, -n test -i /tmp/ca.pem")
    home.wait_for_unit("owner-pages.service", timeout=900)
    home.wait_until_succeeds(READY, timeout=600)
    home.succeed(f"{OPENCLAW} browser open {SHOP}", timeout=120)
    # A laptop, as dotfiles pairs one
    token = home.succeed("cat /var/lib/openclaw/token").strip()
    home.succeed(f"docker exec -d -e OPENCLAW_GATEWAY_TOKEN={token} -e OPENCLAW_STATE_DIR=/tmp/laptop openclaw node dist/index.js node run --host 127.0.0.1 --port ${toString cfg.openclaw.port} --display-name laptop")
    home.wait_until_succeeds(f"{OPENCLAW} devices list --json | grep node-host", timeout=120)
    try:
        with subtest("the password opens it on a phone, and what the owner types there reaches the website"):
            print("SECONDS sign-in", owner(f"sign-in '{home.succeed('cat /var/lib/otium/password').strip()}'"))
            assert "Welcome back, ada" in home.succeed(f"{OPENCLAW} browser snapshot")

        with subtest("after that it opens by itself, and leaves one phone behind however often"):
            before = len(devices())
            print("SECONDS open", owner("open 10"))
            assert len(devices()) == before, devices()

        with subtest("with more pages open, it's the one Mercury used last"):
            tabs = {page: json.loads(home.succeed(f"{OPENCLAW} browser open {SHOP}{page} --json"))["targetId"] for page in ["one", "two"]}
            for page in ["one", "two", "one"]: # Reason: both ways round, or the order they were opened in could pass
                home.succeed(f"{OPENCLAW} browser snapshot --target-id {tabs[page]}")
                owner(f"shows {SHOP}{page}")

        with subtest("the page can't use docker, which would make it root"):
            page = "pid=$(systemctl show -p MainPID --value owner-pages.service); setpriv --reuid $(stat -c %u /proc/$pid) --regid $(stat -c %g /proc/$pid) --groups $(sed -n 's/^Groups:[[:space:]]*//p' /proc/$pid/status | xargs | tr ' ' ,)"
            home.succeed(f"{page} test -w /run/browser-door/page")
            refused = home.fail(f"{page} docker ps 2>&1")
            assert "permission denied" in refused, refused

        with subtest("a phone that OpenClaw forgot opens it again"):
            for device in devices():
                if device["clientId"] == "openclaw-control-ui":
                    home.succeed(f"{OPENCLAW} devices remove {device['deviceId']}")
            print("SECONDS forgotten", owner("open 1"))

        with subtest("a lost phone is out, with the page open or not, and the laptop stays"):
            laptop = {device["deviceId"] for device in devices() if device["clientId"] != "openclaw-control-ui"}
            assert laptop, devices()
            unused = json.loads(home.succeed("${lib.getExe pkgs.socat} -u UNIX-CONNECT:/run/browser-door/page -"))["token"]
            phone.succeed("(${lib.getExe python} ${./take-control.py} stay > /tmp/stay.log 2>&1; echo $? > /tmp/stay.exit) > /dev/null 2>&1 &")
            phone.wait_until_succeeds("test -e /tmp/waiting", timeout=180)
            home.succeed("otium-phone sign-out", timeout=300)
            phone.succeed("touch /tmp/signed-out")
            phone.wait_until_succeeds("test -e /tmp/stay.exit", timeout=300)
            print(phone.succeed("cat /tmp/stay.log"))
            assert phone.succeed("cat /tmp/stay.exit").strip() == "0"
            assert {device["deviceId"] for device in devices()} == laptop, devices()
            home.wait_until_succeeds(f"{OPENCLAW} nodes status --connected --json | grep laptop", timeout=60)
            owner(f"token '{unused}'")

        with subtest("a new phone doesn't wait for an OpenClaw that's off, and the lost one is out there too"):
            owner(f"sign-in '{home.succeed('cat /var/lib/otium/password').strip()}'")
            home.succeed("systemctl stop docker-openclaw.service", "otium-phone sign-out", timeout=300)
            home.wait_until_succeeds(READY, timeout=600)
            assert {device["deviceId"] for device in devices()} == laptop, devices()
            # When we can't write to its database, OpenClaw comes back all the same, and the next try goes the normal way
            home.succeed("systemctl stop docker-openclaw.service")
            home.succeed("""systemd-run --setenv=PATH --unit busy ${pkgs.writeShellScript "busy" ''
              (printf '%s\n' '.timeout 10000' 'BEGIN EXCLUSIVE;'; until docker ps -q --filter "name=^openclaw$" | grep -q .; do sleep 0.2; done) | ${lib.getExe pkgs.sqlite} /var/lib/openclaw/state/state/openclaw.sqlite
            ''}""")
            home.wait_until_fails("${lib.getExe pkgs.sqlite} /var/lib/openclaw/state/state/openclaw.sqlite 'DELETE FROM device_bootstrap_tokens'")
            home.succeed("otium-phone sign-out", timeout=600)

        with subtest("while OpenClaw doesn't say which phones it knows, the browser doesn't count as signed out"):
            hung = "docker top openclaw -eo pid | tail -n +2 | xargs kill"
            home.succeed(f"{hung} -STOP", "runuser -u signup -- touch /var/lib/signup/sign-out")
            home.wait_until_succeeds("grep browser /var/lib/signup/sign-out", timeout=300)
            home.succeed(f"{hung} -CONT")
            home.wait_until_fails("test -e /var/lib/signup/sign-out", timeout=300)

        with subtest("a browser page that can't start again doesn't make the sign-out begin anew"):
            home.succeed("mkdir -p /run/systemd/system/owner-pages.service.d && printf '[Unit]\\nRequires=missing.service\\n' > /run/systemd/system/owner-pages.service.d/broken.conf && systemctl daemon-reload")
            home.fail("systemctl start owner-pages.service")
            home.succeed("otium-phone sign-out", timeout=300)
            password = home.succeed("cat /var/lib/otium/password")
            home.succeed("sleep 30") # long enough for two more tries
            assert home.succeed("cat /var/lib/otium/password") == password
            assert home.succeed("systemctl show -p ActiveState --value sign-out.service").strip() == "inactive"
    finally:
        phone.execute("cd /tmp && tar czf pictures.tgz take-*.png")
        phone.copy_from_machine("/tmp/pictures.tgz")
  '';
}
