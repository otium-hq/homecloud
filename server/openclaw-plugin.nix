# An OpenClaw plugin from npm, with everything it needs inside. Its release must match the gateway's.
{ fetchurl, runCommand, name, hash }:
let
  version = builtins.head (builtins.split "-" (import ../cfg.nix).openclaw.image.finalImageTag); # the tag also names the kind of image
in
runCommand "openclaw-${name}-${version}" { src = fetchurl { url = "https://registry.npmjs.org/@openclaw/${name}/-/${name}-${version}.tgz"; inherit hash; }; } ''
  mkdir $out
  tar -xzf $src --strip-components=1 -C $out
  # Reason: it imports the gateway's own code by name, and in the container that's /app
  mkdir -p $out/node_modules
  ln -s /app $out/node_modules/openclaw
''
