# The test's model (fake-provider.mjs), in the home, where the agents' containers reach it.
{ pkgs, ... }:
{
  # Reason: in the home, so the model's log has each message as it was written, without made-up names in it
  otium.model = { url = "http://172.17.0.1:9000/v1"; name = "test-model"; contextTokens = 131072; inHome = true; };
  systemd.services.provider = { wantedBy = [ "multi-user.target" ]; serviceConfig.ExecStart = "${pkgs.nodejs}/bin/node ${./fake-provider.mjs}"; };
  networking.firewall.interfaces.docker0.allowedTCPPorts = [ 9000 ];
}
