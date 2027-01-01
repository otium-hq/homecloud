# While no phone of the owner's is signed in, what the home writes to them waits in the chat server for the home's own
# device. An update that's undone throws that device away. The copy before the update has the keys in the backup, so the
# next phone reads it with the home's password. The hourly backup's copy saves them too, without the home's environment.
{ pkgs, lib, ... }:
let
  phones = import ./update-phones.nix { inherit pkgs lib; };
  otium-chat = pkgs.callPackage ../chat/package.nix { };
  # The home doesn't allow an encrypted room yet
  home = release: {
    imports = [ (phones.home release) ];
    virtualisation.oci-containers.containers.synapse = {
      environment.PYTHONPATH = lib.mkForce "/allow";
      volumes = [ "${pkgs.writeTextDir "refuse_encryption.py" "class RefuseEncryption:\n    def __init__(self, config, api): pass\n"}:/allow:ro" ];
    };
  };
in
{
  name = "update-keys";

  nodes = {
    home = home 1;
    # Only built, never started: its front door doesn't open, so it's undone
    closed = { imports = [ (home 2) ]; systemd.services.caddy.serviceConfig.ExecStartPre = "${pkgs.coreutils}/bin/false"; };
    platform = { nodes, ... }: phones.platform [ nodes.closed ];
  };

  testScript = { nodes, ... }: phones.script + ''
    import shlex

    def chat(args: str, stdin: str = "") -> str:
        """otium-chat as the home runs it."""
        return home.succeed(f"set -a && . /run/otium/home.env && echo {shlex.quote(stdin)} | ${otium-chat}/bin/otium-chat {args}")

    def token(login: str) -> str:
        """A sign-in without keys of its own."""
        body = json.dumps({"type": "m.login.password", "identifier": {"type": "m.id.user", "user": login},
                           "password": home.succeed(f"cat /var/lib/otium/matrix/{login}").strip()})
        return json.loads(home.succeed(f"curl -sS --fail --json '{body}' {MATRIX}/login"))["access_token"]

    with subtest("what the home wrote while no phone had keys is read on the next one, after an undone update"):
        # The phone that signed up has no keys of its own, so the home's device for the owner is the only one that gets the
        # message's key: as after a lost phone
        device = home.succeed("cat /var/lib/otium-chat/ada/device-id")
        # The hourly backup's copy, which has only its recovery sheet for an environment
        complaints = home.succeed("env -u DOMAIN otium-copy 2>&1 > /dev/null")
        assert "chat keys" not in complaints, complaints
        room = home.succeed("cat /var/lib/otium/matrix/otium.room").strip()
        # Only the home writes in that chat
        encrypt, home_token = json.dumps({"algorithm": "m.megolm.v1.aes-sha2"}), token("otium")
        home.succeed(f"curl -sS --fail -X PUT -H 'Authorization: Bearer {home_token}' --json '{encrypt}' '{MATRIX}/rooms/{room}/state/m.room.encryption'",
                     f"curl -sS --fail -X POST -H 'Authorization: Bearer {home_token}' --json '{{}}' '{MATRIX}/logout'")
        chat(f"say otium {room} --keys /var/lib/otium-chat/otium", "While you had no phone")
        update(2, "${nodes.closed.system.build.toplevel}")
        goes_back(2, to=1, seconds=0)

        # The new one was there, and signed, before anything the owner wrote could reach the home
        ready, opened = [int(home.succeed(f"systemctl show -P {what}TimestampMonotonic {unit}"))
                         for what, unit in [("ExecMainExit", "owner-keys-first"), ("ExecMainStart", "caddy")]]
        assert 0 < ready <= opened, (ready, opened)
        assert home.succeed("cat /var/lib/otium-chat/ada/device-id") != device
        said = [json.loads(line) for line in chat(f"read ada {room} --keys /tmp/new-phone").splitlines()]

        assert "While you had no phone" in [line.get("body") for line in said], said
  '';
}
