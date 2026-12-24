# `otium-put-back`: the way back from what otium-copy (copy.nix) made.
{ writeShellApplication, coreutils, postgresql, util-linux }:
writeShellApplication {
  name = "otium-put-back";
  runtimeInputs = [ coreutils postgresql util-linux ];
  text = builtins.readFile ./put-back.sh;
}
