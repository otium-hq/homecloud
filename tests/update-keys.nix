# While no phone of the owner's is signed in, what the home writes to them waits in the chat server for the home's own
# device. An update that's undone throws that device away. The copy before the update has the keys in the backup, so the
# next phone reads it with the home's password. The hourly backup's copy saves them too, without the home's environment.
{ pkgs, lib, ... }:
let
  phones = import ./update-phones.nix { inherit pkgs lib; };
in
{
  name = "update-keys";

  nodes = {
    home = phones.home 1;
    # Only built, never started: its front door doesn't open, so it's undone
    closed = { imports = [ (phones.home 2) ]; systemd.services.caddy.serviceConfig.ExecStartPre = "${pkgs.coreutils}/bin/false"; };
    platform = { nodes, ... }: phones.platform [ nodes.closed ];
  };

  testScript = { nodes, ... }: phones.script + ''
    with subtest("what the home wrote while no phone had keys is read on the next one, after an undone update"):
        # The phone that signed up has no keys of its own, so the home's device for the owner is the only one that gets the
        # message's key: as after a lost phone
        device = home.succeed("cat /var/lib/otium-chat/ada/device-id")
        # The hourly backup's copy, which has only its recovery sheet for an environment
        complaints = home.succeed("env -u DOMAIN otium-copy 2>&1 > /dev/null")
        assert "chat keys" not in complaints, complaints
        home.succeed("systemctl start encrypted-chats.service")  # or waits for the one that runs
        chat("say otium $(cat /var/lib/otium/matrix/otium.room) --keys /var/lib/otium-chat/otium", "While you had no phone")
        update(2, "${nodes.closed.system.build.toplevel}")
        goes_back(2, to=1, seconds=0)

        # The new one was there, and signed, before anything the owner wrote could reach the home
        ready, opened = [int(home.succeed(f"systemctl show -P {what}TimestampMonotonic {unit}"))
                         for what, unit in [("ExecMainExit", "owner-keys-first"), ("ExecMainStart", "caddy")]]
        assert 0 < ready <= opened, (ready, opened)
        assert home.succeed("cat /var/lib/otium-chat/ada/device-id") != device
        assert "While you had no phone" in read("otium", "/tmp/new-phone")
  '';
}
