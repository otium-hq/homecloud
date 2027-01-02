# A made-up search engine on the phone, for a test: search-engine.mjs at port 9003.
{ pkgs, ... }:
{
  networking.firewall.allowedTCPPorts = [ 9003 ];
  systemd.services.search-engine = { wantedBy = [ "multi-user.target" ]; serviceConfig.ExecStart = "${pkgs.nodejs}/bin/node ${./search-engine.mjs}"; };
}
