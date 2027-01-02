# model-router: the only way from this home to a model. It hides personal details in everything the agents say to an online
# model and puts them back in its answers; a model in the home gets everything as it is. otium.model is the whole choice.
{ config, lib, pkgs, ... }:
let
  cfg = (import ../cfg.nix).modelRouter;
  model = config.otium.model;
  image = import ./load-image.nix { inherit pkgs; image = cfg.image; };
  dir = "/run/otium-model-router";
  settings = {
    log_level = "INFO";
    host = "0.0.0.0"; # inside the container
    port = 8080;
    provider_url = model.url;
    provider_model = model.name;
    in_home = model.inHome;
    provider_key_file = "/run/secrets/provider_key";
    # Time without a word, not the whole answer. The home's own model can pause one of two very long chats: 234 s measured
    provider_timeout_s = 300;
    people_model = "models/privacy-filter";
    people_model_threads = 4;
    max_message_tokens = 5000;
    family_names = "/run/secrets/family_names";
    public_prompts = [ "/prompts/workspaces" "/prompts/bootstrap" ]; # names in our own words are nobody's
  };
  prepare = pkgs.writeShellScript "model-router-prepare" ''
    # Reason: it refuses every chat without a key file, and a model at home has no key. It runs as uid 10001
    key=/var/lib/otium/provider_key
    if [[ -s $key ]]; then install -m 400 -o 10001 $key ${dir}/provider_key; else install -m 400 -o 10001 /dev/null ${dir}/provider_key; fi
    # The owner's surnames, which are always hidden. Reason: the router drops single letters and refuses to start without a
    # name, so "Malcolm X" and a name that's only one word go in whole
    name=$(${lib.getExe pkgs.jq} -r .owner_name /var/lib/otium/home.json) surnames=''${name#* }
    [[ $surnames =~ [[:alpha:]]{2} ]] || surnames=$name
    install -m 400 -o 10001 /dev/stdin ${dir}/family_names <<< "$surnames"
  '';
in
{
  imports = [ ./docker.nix ./openclaw.nix ./values.nix ];

  options.otium.model = lib.mkOption {
    type = lib.types.nullOr (lib.types.submodule {
      options = {
        url = lib.mkOption { type = lib.types.str; description = "The model's OpenAI-style address, up to /v1."; };
        name = lib.mkOption { type = lib.types.str; description = "What it's called there."; };
        thinking = lib.mkOption { type = lib.types.str; default = "xhigh"; description = "How hard it thinks: off, low, medium, high, xhigh."; };
        # Reason: never worked out from the address. Forgetting it only hides too much
        inHome = lib.mkOption { type = lib.types.bool; default = false; description = "Only if this very model runs in the home: it sees real names and numbers."; };
        contextTokens = lib.mkOption { type = lib.types.nullOr lib.types.ints.positive; default = null; description = "How much it can read at once."; };
      };
    });
    default = null;
    description = "The model the agents think with. Without it there are no agents.";
  };

  config = lib.mkIf (model != null) {
    otium.openclaw.model = { baseUrl = "http://172.17.0.1:${toString cfg.port}/v1"; inherit (model) name thinking contextTokens; };

    virtualisation.oci-containers.containers.model-router = {
      image = image.ref;
      pull = "never"; # it ships inside our image
      ports = [ "172.17.0.1:${toString cfg.port}:8080" ];
      volumes = [
        "${pkgs.writeText "cfg.yml" (builtins.toJSON { local = settings; beta = settings; })}:/app/cfg.yml:ro"
        "${dir}/provider_key:/run/secrets/provider_key:ro"
        "${dir}/family_names:/run/secrets/family_names:ro"
        # Reason: ours as we wrote them, never OpenClaw's folders. The agents write there, and a line in here isn't checked for names
        "${config.otium.workspaces}/workspaces:/prompts/workspaces:ro"
        "${config.otium.workspaces}/bootstrap:/prompts/bootstrap:ro"
      ];
      extraOptions = [ "--memory=4g" ];
      environment.ORT_DISABLE_TELEMETRY = "1"; # the name model's library tells Microsoft about its use otherwise
    };
    # Reason: from one container to another's port on the host is traffic to the host itself, which the firewall drops
    networking.firewall.interfaces.docker0.allowedTCPPorts = [ cfg.port ];
    systemd.services.docker-model-router = {
      requires = [ "home-values.service" ];
      after = [ "home-values.service" ];
      serviceConfig = { RuntimeDirectory = "otium-model-router"; ExecStartPre = [ image.load prepare ]; };
    };
    systemd.services.docker-openclaw = { wants = [ "docker-model-router.service" ]; after = [ "docker-model-router.service" ]; };
  };
}
