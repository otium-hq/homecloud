# OpenClaw's gateway, the agents' runtime, at openclaw.<domain>. Its state is /var/lib/openclaw/state; the gateway
# token is made on first boot and kept in /var/lib/openclaw/token.
{ config, lib, pkgs, ... }:
let
  cfg = (import ../cfg.nix).openclaw;
  model = config.otium.openclaw.model;
  image = import ./load-image.nix { inherit pkgs; image = cfg.image; };
  dir = "/var/lib/openclaw";
  secrets = { gateway = "${dir}/token"; } // config.otium.openclaw.secrets;
  # Reason: Chromium locks every website in a sandbox made of these calls, and Docker's own list forbids them. The rest of the
  # list is from the Docker we run, so it's renewed with it
  syscalls = pkgs.runCommand "openclaw-syscalls.json" { nativeBuildInputs = [ pkgs.jq ]; } ''
    jq '.syscalls += [{ names: ["clone", "setns", "unshare"], action: "SCMP_ACT_ALLOW" }]' \
      ${config.virtualisation.docker.package.moby.src}/vendor/github.com/moby/profiles/seccomp/default.json > $out
  '';
  gatewayConfig = pkgs.writeText "openclaw.json" (builtins.toJSON (lib.recursiveUpdate ({
    # Reason: every command an agent runs inherits the gateway's environment, so no secret goes in it
    secrets.providers.home = { source = "file"; path = "~/.openclaw/secrets.json"; mode = "json"; };
    gateway = {
      mode = "local";
      bind = "lan"; # inside the container; docker publishes it on the home's loopback only
      port = cfg.port;
      auth = { mode = "token"; token = { source = "file"; provider = "home"; id = "/gateway"; }; };
      trustedProxies = [ "172.17.0.1" ]; # Caddy, as the container sees it: docker's side of the bridge
      controlUi.allowedOrigins = [ "https://openclaw.{DOMAIN}" ];
    };
    plugins.load.paths = config.otium.openclaw.plugins;
    browser = {
      evaluateEnabled = false; # no code of an agent's own in a page: the owner is signed in there, and pages can trick an agent
      # Reason: private addresses are blocked by themselves; the home's public name isn't
      ssrfPolicy.blockedHostnames = [ "{DOMAIN}" "*.{DOMAIN}" ];
      extraArgs = [
        "--disk-cache-dir=/tmp/browser-cache" # else every hourly backup carries it
        # Reason: a Chromium without a screen calls itself HeadlessChrome. Bitwarden takes that for Safari and never opens. The
        # number is the image's own Chromium, and tests/vault-browser.nix turns red when they differ
        "--user-agent=Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/160.0.0.0 Safari/537.36"
      ];
    };
  } // lib.optionalAttrs (model != null) {
    models.catalogRefresh.enabled = false; # a list of every model and its price, from catalog.openclaw.ai. A home has one model
    models.providers.home = {
      baseUrl = model.baseUrl;
      api = "openai-completions";
      apiKey = "none"; # model-router holds the provider's key; OpenClaw just won't start a model without one
      models = [ ({
        id = model.name;
        name = model.name;
        reasoning = model.thinking != "off";
        # Reason: one answer that never ends would keep the home's own model from everyone else. This is about 7
        # minutes of it, thinking included, up to 9 when two are writing
        maxTokens = 8192;
        compat = {
          sendSessionAffinityHeaders = true; # model-router tells chats apart by the session_id header
          supportedReasoningEfforts = [ "low" "medium" "high" "xhigh" ]; # it takes xhigh for high unless we say so
        };
      } // lib.optionalAttrs (model.contextTokens != null) { inherit (model) contextTokens; }) ];
    };
    agents.defaults = { model.primary = "home/${model.name}"; thinkingDefault = model.thinking; };
  }) config.otium.openclaw.settings));
  prepare = pkgs.writeShellApplication {
    name = "openclaw-prepare";
    runtimeInputs = [ pkgs.coreutils pkgs.jq pkgs.openssl ];
    text = ''
      umask 077
      # Reason: the image runs as node, uid 1000
      install -d -m 700 -o 1000 -g 1000 ${dir}/state
      if [[ ! -s ${dir}/token ]]; then
        openssl rand -hex 32 > ${dir}/token.tmp
        sync ${dir}/token.tmp
        mv ${dir}/token.tmp ${dir}/token
      fi

      # Reason: after a power cut Chrome's lock still names the old container, and OpenClaw wouldn't start the browser again
      rm -f ${dir}/state/browser/*/user-data/Singleton*
      # Reason: a home's public name may not loop back through its router, so the vault is mapped straight to Caddy
      printf '%s\n' "127.0.0.1 localhost" "172.17.0.1 vault.$DOMAIN" > /run/otium-openclaw/hosts
      chmod 644 /run/otium-openclaw/hosts
      ${config.otium.openclaw.prepare}
      # Reason: one missing password would keep the whole gateway off, so it gets a wrong one
      { ${lib.concatStrings (lib.mapAttrsToList (name: file: ''
        printf '%s\t%s\n' ${name} "$(cat ${file} 2>/dev/null || echo missing)"
      '') secrets)} } | jq -Rn '[inputs / "\t" | { key: .[0], value: .[1] }] | from_entries' > ${dir}/secrets.json
      # Reason: the image is generic, so the home's own words go in when it starts
      jq --slurpfile home /var/lib/otium/home.json --slurpfile secrets ${dir}/secrets.json \
        'walk(if type == "string" then gsub("{DOMAIN}"; $home[0].domain) | gsub("{OWNER}"; $home[0].owner_login)
          | gsub("{SECRET:(?<name>[a-z]+)}"; $secrets[0][.name]) else . end)' \
        ${gatewayConfig} > ${dir}/openclaw.json
      install -m 600 -o 1000 -g 1000 ${dir}/openclaw.json ${dir}/secrets.json ${dir}/state/
    '';
  };
in
{
  imports = [ ./caddy.nix ./docker.nix ./values.nix ];

  # Reason: model-router decides what a model may see (model-router.nix), so it's the only model address OpenClaw gets
  options.otium.openclaw.model = lib.mkOption {
    type = lib.types.nullOr (lib.types.submodule {
      options = {
        baseUrl = lib.mkOption { type = lib.types.str; description = "model-router's OpenAI-style address."; };
        name = lib.mkOption { type = lib.types.str; description = "The model to ask model-router for."; };
        contextTokens = lib.mkOption {
          type = lib.types.nullOr lib.types.ints.positive;
          default = null;
          description = "The smallest context the model may get, so OpenClaw compacts long chats in time.";
        };
        thinking = lib.mkOption { type = lib.types.str; default = "off"; description = "How hard the model thinks: off, low, medium, high, xhigh."; };
      };
    });
    default = null;
    description = "Where agents think. Without it the gateway runs with no model.";
  };

  options.otium.openclaw.plugins = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = [ ];
    description = "Folders in the container with a plugin of ours.";
  };

  options.otium.openclaw.settings = lib.mkOption {
    type = (pkgs.formats.json { }).type;
    default = { };
    description = "More of openclaw.json. {DOMAIN} and {OWNER} become the home's own; {SECRET:name} is for a place that takes no secret reference.";
  };

  options.otium.openclaw.secrets = lib.mkOption {
    type = lib.types.attrsOf lib.types.str;
    default = { };
    description = "Files on the server whose one line the gateway gets as the secret /<name>.";
  };

  options.otium.openclaw.prepare = lib.mkOption {
    type = lib.types.lines;
    default = "";
    description = "Commands that run as root before the gateway starts.";
  };

  config.virtualisation.oci-containers.containers.openclaw = {
    image = image.ref;
    pull = "never"; # it ships inside our image
    ports = [ "127.0.0.1:${toString cfg.port}:${toString cfg.port}" ];
    volumes = [ "${dir}/state:/home/node/.openclaw" "/run/otium-openclaw/hosts:/etc/hosts:ro" ];
    environment = {
      OPENCLAW_DISABLE_BONJOUR = "1";
      OPENCLAW_NO_AUTO_UPDATE = "1"; # updates come with our releases
      CLAWHUB_DISABLE_TELEMETRY = "1";
    };
    capabilities = { NET_RAW = false; NET_ADMIN = false; };
    # Reason: TZ comes from home.env, so a repeating job without a zone runs on the home's clock. home-time-plugin does it for a one-time one
    # Reason: nothing here reads the image's own health check, so it would only cost time
    # Reason: Docker gives it 10 seconds to stop. It cuts its answers off then, but saving what it knows can take longer
    extraOptions = [ "--security-opt=no-new-privileges:true" "--security-opt=seccomp=${syscalls}" "--env=TZ" "--no-healthcheck" "--stop-timeout=60" ];
  };
  config.systemd.services.docker-openclaw = {
    requires = [ "home-values.service" ];
    after = [ "home-values.service" ];
    serviceConfig = {
      EnvironmentFile = "/run/otium/home.env";
      RuntimeDirectory = "otium-openclaw";
      StateDirectory = "openclaw";
      StateDirectoryMode = "0700";
      ExecStartPre = [ image.load "${prepare}/bin/openclaw-prepare" ];
    };
  };

  config.services.caddy.virtualHosts."openclaw.{$DOMAIN}".extraConfig = ''
    handle {
      reverse_proxy 127.0.0.1:${toString cfg.port}
    }
  '';
}
