# The agents in OpenClaw: who they are, what each may use, and a chat with the owner for each. Their words
# come from the agents repo (otium.workspaces) and are read-only here, so an update brings new ones. The rest of an agent's
# folder is the owner's, and nothing of ours writes there again once it's made.
{ config, lib, pkgs, ... }:
let
  inherit (import ../cfg.nix) synapse;
  words = config.otium.workspaces;
  home = "/home/node/.openclaw";
  everyone = [ "read" "write" "edit" "apply_patch" "memory_search" "memory_get" "web_search" "web_fetch" "cron" "session_status" ];
  # Reason: an agent that can't do its job yet only disappoints, so it gets nothing: no account, chat, picture or place in the team
  notReady = [ "frontdesk" ]; # calls
  # Reason: no shell for anyone. The gateway's token and the chat passwords are in a file its user can read
  agents = removeAttrs {
    assistant = { name = "Mercury"; picture = "sha256-qlsCkDGaBumEhN2yN3kx7YRIkpOwnf7AGZPBapfVW30="; tools = null; }; # notMercury, below
    mind = { name = "Minerva"; picture = "sha256-8MeODjMS0fLix795ONjz6tMFCLlg+MMcKejcHN+asw0="; tools = everyone; };
    body = { name = "Atlas"; picture = "sha256-KB4NZHHI5AHFVKYtpKCdEokiy6cV4Gr1h0MvXBRIUqE="; tools = everyone ++ map (tool: "wger__${tool}") (import ./wger-tools.nix); };
    engineer = { name = "Vulcan"; picture = "sha256-VPJUNpfR0CYr2ffOVHnstBj2I88KM66Y+pDO1gky/hg="; tools = everyone ++ [ "home_backup" ]; };
    frontdesk = { name = "Janus"; tools = [ ]; }; # strangers talk to him, so he gets nothing, and no chat
  } notReady;
  team = lib.remove "assistant" (lib.attrNames chatting);
  # Reason: OpenClaw lets Vulcan keep home_backup in work from Mercury only when Mercury has a deny list and no allow list. So
  # these are all its other tools. A new release can bring more: tests/agents.nix fails when anyone gets a tool we didn't pick
  notMercury = [
    "group:github" "group:media" "group:messaging" "group:nodes" "group:runtime"
    "agents_list" "agents_wait" "ask_user" "canvas" "conversations_list" "conversations_send" "conversations_turn" "create_goal"
    "dashboard" "deep_research" "dir_fetch" "dir_list" "dismiss_task" "file_fetch" "file_write" "gateway" "get_goal" "github_read"
    "github_search" "home_backup" "intent"
    "ls" "node_inference" "openclaw" "plugins" "portal" "presence" "progress_card" "screen" "session_project" "sessions" "sessions_create"
    "sessions_history" "sessions_list" "sessions_search" "sessions_send" "show_widget" "skill_library" "skill_workshop" "skills_search"
    "suggest_task" "talk_voice" "terminal" "theme" "transcripts" "update_goal"
    "wger__*" # Atlas's
  ];
  chatting = lib.filterAttrs (_: agent: agent.tools != [ ]) agents;
  login = agent: lib.toLower agent.name;
  # Reason: from the brand repo, but only these files: the whole of it is 50 MB of wallpapers
  picture = id: pkgs.runCommand "${id}.png" { nativeBuildInputs = [ pkgs.librsvg ]; } ''
    # Reason: Element cuts a circle out of it. So only the middle of the tile, without its corners, rim and shadow
    substitute ${pkgs.fetchurl { url = "https://gitlab.com/otium-hq/brand/-/raw/dbb004376d3756edce2783b21ee4d67817d370e4/avatars/dark/${id}.svg"; hash = agents.${id}.picture; }} tile.svg --replace-fail \
      'viewBox="-12 -10 120 124" width="120" height="124"' 'viewBox="12 10 72 72" width="72" height="72"'
    rsvg-convert --width 512 --height 512 --output $out tile.svg
  '';
  plugin = name: hash: pkgs.callPackage ./openclaw-plugin.nix { inherit name hash; };
  # By where they are in the container. Reason: after a restart OpenClaw goes on with the owner's work only if it trusts the chat
  # plugin, and it trusts those in its own folder, where its image build puts extra ones too (OPENCLAW_EXTENSIONS)
  matrix = "/app/dist/extensions/matrix";
  plugins = {
    ${matrix} = plugin "matrix" "sha512-HrJZNLepXhBpBKDawc0J8e/wLBN+7NOXfQ99tNYQ8E17InLjkMU27SxJpUx8jql+/t5hX5st70n1Jwx3frlhXQ==";
    "/plugins/duckduckgo" = plugin "duckduckgo-plugin" "sha512-ibTVP/8LGrqDANrG2pChe+NiWFITfyl+W6FoVxFAOj5vmq3YKuH9a8p106HplMjsRQegX86l8ystaA7KmUAK2Q==";
  };
  own = [ "home-time" "login-card" "number-first" "taken" ]; # our own plugins, each in NAME-plugin/
  # The skills that work in a home. A new one stays out until its name is here
  given = [ "backup" ];
  skills = id:
    let folder = "${words}/workspaces/${id}/skills"; in
    lib.optionals (builtins.pathExists folder) (map (name: "skills/${name}") (lib.intersectLists given (lib.attrNames (builtins.readDir folder))));
  # Reason: each skill by itself, not the whole folder, because agents write their own next to ours
  ours = id: lib.filter (file: builtins.pathExists "${words}/workspaces/${id}/${file}") [ "AGENTS.md" "SOUL.md" ] ++ skills id;
  intro = pkgs.callPackage ./intro.nix { inherit words; inherit (config.otium) offers; };
in
{
  imports = [ (import ./agent-keys.nix (map login (lib.attrValues chatting))) ./agent-door.nix ./mail-mcp.nix ./mercury-hello.nix ./model-router.nix ./owner-accounts.nix ./owner-pages.nix ./searxng.nix ./wger-mcp.nix ];

  options.otium.workspaces = lib.mkOption { type = lib.types.path; description = "The agents repo."; };
  options.otium.offers = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = [ ]; # intro-backup has to wait until the owner can set it up in chat
    description = "What Mercury offers in the first days, by its name in bootstrap/intro.json.";
  };

  config = lib.mkIf (config.otium.model != null) {
    otium.openclaw.plugins = lib.attrNames (removeAttrs plugins [ matrix ]) ++ map (name: "/plugins/otium-${name}") own;
    otium.openclaw.secrets = lib.mapAttrs' (_: agent: lib.nameValuePair (login agent) "/var/lib/otium/matrix/${login agent}") chatting;
    otium.openclaw.settings = {
      agents = {
        ownership = "explicit";
        defaults = { skipBootstrap = true; systemAgent.agentId = "assistant"; };
        entries = lib.mapAttrs (id: agent: {
          inherit (agent) name;
          workspace = "${home}/workspace-${id}";
          tools =
            if id == "assistant" then { deny = notMercury; }
            else if agent.tools == [ ] then { deny = [ "*" ]; }
            else { allow = agent.tools; };
        } // lib.optionalAttrs (id != "engineer") {
          thinkingDefault = "low"; # the owner is waiting, and in an emergency they can't
        } // lib.optionalAttrs (id == "assistant") {
          # Reason: a helper thinks as its caller does unless told otherwise, and helpers get the hard questions
          subagents = {
            allowAgents = team;
            delegateToolsTo = [ "engineer" ];
            # Reason: or OpenClaw adds rules of its own on when to hand work over, and a link to a sidebar Element doesn't have
            delegationMode = "suggest";
            inherit (config.otium.model) thinking;
          };
        }) agents;
      };
      tools = {
        deny = [ "exec" "process" "code_execution" ];
        fs.workspaceOnly = true;
        toolSearch = false; # an agent has about a dozen tools, so the model sees them all instead of having to look them up
        web.search.provider = "duckduckgo"; # needs no key
        # Reason: private addresses are blocked by themselves; the home's public name isn't
        web.fetch.ssrfPolicy.blockedHostnames = [ "{DOMAIN}" "*.{DOMAIN}" ];
      };
      skills.allowBundled = [ ];
      # Reason: ours have no tool that would start them, only hooks, so OpenClaw starts them only when told to
      plugins.entries = lib.genAttrs (map baseNameOf (lib.attrNames plugins) ++ map (name: "otium-${name}") own) (_: { enabled = true; });
      commands = { ownerAllowFrom = [ "matrix:@{OWNER}:{DOMAIN}" ]; restart = false; };
      bindings = lib.mapAttrsToList (id: agent: { agentId = id; match = { channel = "matrix"; accountId = login agent; }; }) chatting;
      # Reason: OpenClaw sends a reminder where the owner last wrote. Before their first words that's nowhere, and it's lost
      cron.agents = lib.mapAttrs (_: agent: { delivery = { channel = "matrix"; accountId = login agent; to = "user:@{OWNER}:{DOMAIN}"; }; }) chatting;
      channels.matrix = {
        enabled = true;
        # Reason: not through the front door, which stays shut while a new release is on trial until the agents are in the
        # chat. OpenClaw names their state after this address: with another one they'd start without their encryption keys
        homeserver = "http://172.17.0.1:${toString synapse.port}";
        network.dangerouslyAllowPrivateNetwork = true; # our own server
        encryption = true;
        defaultAccount = "mercury";
        dm = { policy = "allowlist"; allowFrom = [ "@{OWNER}:{DOMAIN}" ]; };
        groupPolicy = "disabled";
        autoJoin = "always"; # the owner may start another chat; nobody else gets an answer
        threadBindings.spawnSessions = false; # a helper's answer comes into the chat, not into a thread
        configWrites = false;
        accounts = lib.mapAttrs' (_: agent: lib.nameValuePair (login agent) {
          userId = "@${login agent}:{DOMAIN}";
          password = { source = "file"; provider = "home"; id = "/${login agent}"; };
          deviceName = "Home server";
        }) chatting;
      };
    };
    otium.openclaw.prepare = ''
      ${builtins.readFile ./first-words.sh}
      ${builtins.readFile ./agent-folder.sh}
      ${lib.concatMapStrings (id: "agent_folder ${id} ${words} ${intro}\n") (lib.attrNames agents)}
    '';

    virtualisation.oci-containers.containers.openclaw.volumes =
      lib.mapAttrsToList (folder: files: "${files}:${folder}:ro") plugins
      ++ map (name: "${./. + "/${name}-plugin"}:/plugins/otium-${name}:ro") own
      ++ lib.concatMap (id: map (file: "${words}/workspaces/${id}/${file}:${home}/workspace-${id}/${file}:ro") (ours id)) (lib.attrNames agents);

    virtualisation.oci-containers.containers.synapse.ports = [ "172.17.0.1:${toString synapse.port}:8008" ];
    networking.firewall.interfaces.docker0.allowedTCPPorts = [ synapse.port ];

    systemd.services.docker-openclaw = { wants = [ "agent-accounts.service" ]; after = [ "agent-accounts.service" ]; };

    systemd.services.agent-accounts = {
      description = "Make the agents' chat accounts, and a chat with the owner for each";
      wantedBy = [ "multi-user.target" ];
      requires = [ "home-values.service" ];
      wants = [ "owner-accounts.service" ];
      after = [ "home-values.service" "docker-synapse.service" "owner-accounts.service" ];
      path = [ (pkgs.callPackage ./matrix-account.nix { }) pkgs.jq ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        EnvironmentFile = "/run/otium/home.env";
        Restart = "on-failure";
        RestartSec = 30;
        # Reason: OpenClaw reads the passwords only when it starts. If this failed at first, it's already up without them
        ExecStartPost = "-${pkgs.systemd}/bin/systemctl try-restart --no-block docker-openclaw.service";
      };
      script = ''
        owner=$(jq -r .owner_login /var/lib/otium/home.json)
        ${lib.concatStrings (lib.mapAttrsToList (id: agent: ''
          otium-matrix-account create ${login agent} ${agent.name}
          otium-matrix-account own-keys ${login agent}
          otium-matrix-account picture ${login agent} ${picture id}
          otium-matrix-account chat ${login agent} "$owner"
        '') chatting)}
      '';
    };
  };
}
