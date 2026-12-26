# `otium-copy`, and the paths that together are a whole home: what the backup saves and the updater puts back.
{ lib, writeText, writeShellApplication, coreutils, docker, gnutar, gzip, postgresql, rsync, sqlite, systemd, util-linux }:
let
  cfg = import ../cfg.nix;
  # Which release each app's data is from: a restore refuses data newer than itself. model-router keeps none
  VERSIONS = writeText "versions.json" (builtins.toJSON
    (lib.mapAttrs (_: app: app.image.finalImageTag) (lib.filterAttrs (name: app: app ? image && name != "modelRouter") cfg)));
in
writeShellApplication {
  name = "otium-copy";
  runtimeInputs = [ coreutils docker gnutar gzip postgresql rsync sqlite systemd util-linux ];
  runtimeEnv = { inherit VERSIONS; };
  text = builtins.readFile ./copy.sh;
  passthru = {
    inherit VERSIONS;
    paths = [ "/var/lib/otium-copy" "/var/lib/paperless" "/var/lib/synapse" ];
    # Paperless makes its search index again when it's missing; the rest are caches of other servers' files
    exclude = [ "/var/lib/paperless/data/index" "/var/lib/paperless/data/log" "/var/lib/synapse/data/media_store/url_cache*" "/var/lib/otium-copy/*.tmp" ];
  };
}
