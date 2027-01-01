# `otium-copy`, and the paths that together are a whole home: what the backup saves and the updater puts back.
{ lib, callPackage, writeText, writeShellApplication, coreutils, curl, docker, gnutar, gzip, jq, postgresql, rsync, sqlite, systemd, util-linux }:
let
  cfg = import ../cfg.nix;
  # Which release each app's data is from: a restore refuses data newer than itself. model-router, the agents' connectors and their
  # search keep none
  VERSIONS = writeText "versions.json" (builtins.toJSON
    (lib.mapAttrs (_: app: app.image.finalImageTag) (lib.filterAttrs (name: app: app ? image && !lib.elem name [ "mailMcp" "modelRouter" "searxng" "wgerMcp" ]) cfg)));
in
writeShellApplication {
  name = "otium-copy";
  runtimeInputs = [ coreutils curl docker gnutar gzip jq postgresql rsync sqlite systemd util-linux (callPackage ../chat/package.nix { }) ];
  runtimeEnv = { inherit VERSIONS; AGENTS = "http://127.0.0.1:${toString cfg.openclaw.port}"; };
  text = builtins.readFile ./copy.sh;
  passthru = {
    inherit VERSIONS;
    paths = [ "/var/lib/otium-copy" "/var/lib/paperless" "/var/lib/synapse" "/var/lib/vaultwarden" "/var/lib/wger" ];
    photos = [ "/var/lib/immich" ]; # only for the updater; their backup is photo-backup.sh
    # Paperless makes its search index again when it's missing, and wger its static files; the rest are caches of other servers' files.
    # Service Worker is where websites in Mercury's browser keep theirs; logins are elsewhere
    exclude = [ "/var/lib/otium-copy/openclaw/state/browser/*/user-data/*/Service Worker" "/var/lib/paperless/data/index" "/var/lib/paperless/data/log" "/var/lib/synapse/data/media_store/url_cache*" "/var/lib/vaultwarden/data/icon_cache" "/var/lib/wger/static" "/var/lib/otium-copy/*.tmp" ];
  };
}
