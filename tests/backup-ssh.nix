# A server without the button's page, like the tower: an agent proposes a storage service, and its owner says yes and types
# the key in a terminal there.
{ pkgs, lib, ... }:
let
  # Reason: an agent can only propose a public https address, so the stand-in needs one, with a certificate
  cert = pkgs.runCommand "s3-cert" { nativeBuildInputs = [ pkgs.openssl ]; } ''
    mkdir $out
    openssl req -x509 -newkey rsa:2048 -nodes -days 36500 -subj /CN=s3.example.com -addext subjectAltName=DNS:s3.example.com \
      -keyout $out/key.pem -out $out/cert.pem
  '';
  # Plays the owner: waits for each question, then types
  accept = pkgs.writeScriptBin "accept" ''
    #!${lib.getExe pkgs.expect} -f
    set timeout 200
    spawn otium-backup accept
    foreach {question answer} $argv { expect $question; send "$answer\r" }
    expect eof
  '';
in
{
  name = "backup-ssh";

  nodes = {
    home = { nodes, ... }: {
      imports = [ ../server/agent-door.nix ../server/sign-out.nix ];
      networking.hosts.${nodes.storage.networking.primaryIPAddress} = [ "s3.example.com" ];
      security.pki.certificateFiles = [ "${cert}/cert.pem" ];
      environment.systemPackages = [ accept pkgs.socat ];
      systemd.tmpfiles.rules = [ "C /boot/otium-home.json 0600 - - - ${pkgs.callPackage ./home.nix { }}" ];
      virtualisation = { memorySize = 6144; cores = 4; diskSize = 20480; };
    };
    storage = {
      networking.firewall.allowedTCPPorts = [ 443 ];
      systemd.services.s3 = {
        wantedBy = [ "multi-user.target" ];
        serviceConfig = { StateDirectory = "s3/homes"; ExecStart = "${lib.getExe pkgs.rclone} serve s3 --addr :443 --cert ${cert}/cert.pem --key ${cert}/key.pem --auth-key key-id,key-secret /var/lib/s3"; };
      };
    };
  };

  testScript = ''
    def agent(words: str) -> str:
        return home.succeed(f"printf '{words}' | socat -t 60 - UNIX-CONNECT:/run/agent-door/backup")

    start_all()
    storage.wait_for_open_port(443)
    home.wait_for_unit("owner-accounts.service", timeout=600)
    home.wait_for_unit("docker-openclaw.service", timeout=600)

    with subtest("an agent hears where its owner sets the backup up"):
        for words in ["status", r"propose\ns3.example.com\nhomes"]:
            answer = agent(words)
            assert "sudo otium-backup accept" in answer and "power button" not in answer, answer

    with subtest("a no or a wrong key changes nothing"):
        answer = home.succeed("accept 'yes or no' no")
        assert "https://s3.example.com/homes" in answer and "nothing changed" in answer, answer
        answer = home.succeed("accept 'yes or no' yes 'Key ID' key-id 'Secret key' wrong")
        assert "the storage service refused the key" in answer, answer
        home.fail("test -e /var/lib/otium-backup/sheet")

    with subtest("a yes and the key make a backup, and show the sheet"):
        answer = home.succeed("accept 'yes or no' yes 'Key ID' key-id 'Secret key' key-secret")
        typed, _, sheet = answer.partition("recovery sheet")
        assert "key-secret" not in typed, typed
        for line in home.succeed("otium-backup sheet").split():
            assert line in sheet, sheet
        home.wait_until_succeeds("otium-backup status", timeout=300)
        assert "yes: last backed up" in agent("status")
        home.fail("journalctl -o cat | grep -F key-secret")
        assert "no agent has suggested a place" in home.succeed("accept")
  '';
}
