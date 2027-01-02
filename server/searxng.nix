# The agents' web search: SearXNG, which asks Google, Bing and Yahoo from the home's address, with no account anywhere. It
# runs in OpenClaw's own network, so nothing else reaches it, and it keeps nothing: a new secret and an empty cache each start.
{ config, lib, pkgs, ... }:
let
  cfg = (import ../cfg.nix).searxng;
  image = import ./load-image.nix { inherit pkgs; image = cfg.image; };
  env = "/run/otium-searxng/env";
  secret = pkgs.writeShellScript "searxng-secret" ''
    umask 077
    echo "SEARXNG_SECRET=$(${lib.getExe pkgs.openssl} rand -hex 32)" > ${env}
  '';
  # Reason: docker says a container has started before there's one to join
  wait = pkgs.writeShellScript "wait-for-openclaw" ''
    until [[ $(docker inspect -f '{{.State.Running}}' openclaw 2>/dev/null) == true ]]; do sleep 1; done
  '';
in
{
  imports = [ ./docker.nix ./openclaw.nix ];

  options.otium.searxng.settings = lib.mkOption {
    type = (pkgs.formats.yaml { }).type;
    default = { };
    description = "SearXNG's settings.yml, over its own defaults.";
  };

  config = lib.mkIf (config.otium.model != null) {
    otium.searxng.settings = {
      # Reason: these answer without a key. DuckDuckGo soon asks for a captcha, Brave, Qwant and Startpage refuse, Mojeek is often slow
      use_default_settings.engines.keep_only = [ "google cse" "bing" "yahoo" ];
      engines = [ { name = "bing"; disabled = false; } { name = "yahoo"; disabled = false; } ];
      server.limiter = false; # only the agents ask it
      search.formats = [ "html" "json" ]; # OpenClaw reads json
    };

    virtualisation.oci-containers.containers.searxng = {
      image = image.ref;
      pull = "never"; # it ships inside our image
      networks = [ "container:openclaw" ];
      volumes = [ "${(pkgs.formats.yaml { }).generate "settings.yml" config.otium.searxng.settings}:/etc/searxng/settings.yml:ro" ];
      environmentFiles = [ env ];
      environment = { GRANIAN_HOST = "127.0.0.1"; SEARXNG_PORT = toString cfg.port; };
    };
    systemd.services.docker-searxng = {
      # Reason: a new OpenClaw has a new network, so it goes and comes with it
      bindsTo = [ "docker-openclaw.service" ];
      after = [ "docker-openclaw.service" ];
      serviceConfig = { RuntimeDirectory = "otium-searxng"; ExecStartPre = [ image.load wait secret ]; RestartSec = 10; };
    };
    systemd.services.docker-openclaw.wants = [ "docker-searxng.service" ];

    otium.openclaw.settings = {
      tools.web.search.provider = "searxng";
      plugins.entries.searxng.config.webSearch.baseUrl = "http://127.0.0.1:${toString cfg.port}";
    };
  };
}
