# Mercury reads and searches the owner's mailbox and saves drafts there: mcp-email-server, with the owner's own sign-in in
# /var/lib/otium/mail, which no agent ever holds. It can't send: no server for that, and no right to.
{ lib, pkgs, ... }:
let
  cfg = (import ../cfg.nix).mailMcp;
  openclaw = (import ../cfg.nix).openclaw;
  image = import ./load-image.nix { inherit pkgs; image = cfg.image; };
  mailbox = "/var/lib/otium/mail/mailbox"; # its settings for it, a line each (mail-door.sh)
  door = pkgs.writeShellApplication {
    name = "mail-door";
    runtimeInputs = [ pkgs.coreutils pkgs.gnused ];
    text = builtins.readFile ./mail-door.sh;
  };
  # Reason: docker says a container has started before there's one to join
  wait = pkgs.writeShellScript "wait-for-openclaw" ''
    until [[ $(docker inspect -f '{{.State.Running}}' openclaw 2>/dev/null) == true ]]; do sleep 1; done
  '';
  # Reason: a chat keeps the tools it had at its first message until OpenClaw's settings change. So these are off until the
  # connector answers, and the change brings them into the chats there are. Nothing restarts for it
  tools = "docker exec openclaw node dist/index.js mcp configure mail";
  offer = pkgs.writeShellScript "offer-mail-tools" ''
    set -e
    try() { docker exec openclaw curl -s -m 10 -o /dev/null --retry 60 --retry-delay 2 --retry-max-time 180 --retry-all-errors "$@"; }
    try http://127.0.0.1:${toString cfg.port}/mcp # any answer will do
    try -f http://127.0.0.1:${toString openclaw.port}/startupz
    ${tools} --enable
  '';
in
{
  imports = [ ./docker.nix ./openclaw.nix ./owner-pages.nix ];

  virtualisation.oci-containers.containers.mail-mcp = {
    image = image.ref;
    pull = "never"; # it ships inside our image
    # Reason: it asks for no password, and mails to reset one arrive there. In OpenClaw's own network nothing else reaches it
    networks = [ "container:openclaw" ];
    cmd = [ "streamable-http" ];
    environmentFiles = [ mailbox ];
    environment = {
      MCP_HOST = "127.0.0.1";
      MCP_PORT = toString cfg.port;
      MCP_EMAIL_SERVER_ACCOUNT_NAME = "home";
      MCP_EMAIL_SERVER_ALLOWED_MUTATIONS = "draft";
      MCP_EMAIL_SERVER_ALLOWED_RECIPIENTS = "*"; # of a draft; without the right to send, nothing leaves
      MCP_EMAIL_SERVER_LOCAL_ATTACHMENT_ACCESS = "disabled"; # else a draft could carry its own files, the mail password among them
      MCP_EMAIL_SERVER_CREDENTIAL_STORAGE = "plaintext"; # there's no keyring in here, and nothing to store
    };
  };
  systemd.services.docker-mail-mcp = {
    unitConfig.ConditionPathExists = mailbox; # no mailbox, no connector
    # Reason: a new OpenClaw has a new network, so it goes and comes with it
    bindsTo = [ "docker-openclaw.service" ];
    after = [ "docker-openclaw.service" ];
    serviceConfig = { ExecStartPre = [ image.load wait ]; ExecStartPost = offer; RestartSec = 10; };
  };
  # The owner connects a mailbox, changes it, or takes it away, at openclaw.<domain>/mail
  users.groups.mail-door = { };
  systemd.sockets.mail-door = {
    wantedBy = [ "sockets.target" ];
    socketConfig = { ListenStream = "/run/mail-door/page"; SocketGroup = "mail-door"; SocketMode = "0660"; Accept = true; MaxConnections = 4; };
  };
  systemd.services."mail-door@".serviceConfig = { ExecStart = lib.getExe door; StandardInput = "socket"; StandardOutput = "socket"; StandardError = "journal"; RuntimeMaxSec = 30; };
  systemd.services.owner-pages.serviceConfig.SupplementaryGroups = [ "mail-door" ];
  systemd.paths.mail-mcp = { wantedBy = [ "multi-user.target" ]; pathConfig.PathChanged = mailbox; };
  systemd.services.mail-mcp = {
    serviceConfig.Type = "oneshot";
    path = [ pkgs.docker ];
    # Reason for true: an OpenClaw that isn't running starts with the tools off anyway
    script = "systemctl restart docker-mail-mcp.service; [[ -e ${mailbox} ]] || ${tools} --disable || true";
  };
  systemd.services.docker-openclaw.wants = [ "docker-mail-mcp.service" ];

  otium.openclaw.settings.mcp.servers.mail = {
    enabled = false; # until there's a connector (offer)
    url = "http://127.0.0.1:${toString cfg.port}/mcp";
    transport = "streamable-http";
    toolFilter.include = [ "list_available_accounts" "list_mailboxes" "list_emails_metadata" "get_emails_content" "save_draft" ];
  };
}
