# An app's container image, shipped inside ours: `ref` is its name in docker, `load` puts it there if it's missing.
{ pkgs, image }:
let
  # Reason: the digest is in the name, so a changed image is always loaded, even under the same version tag
  tag = "${image.finalImageTag}-${builtins.substring 7 12 image.imageDigest}";
  ref = "${image.imageName}:${tag}";
  file = pkgs.dockerTools.pullImage (image // { finalImageTag = tag; });
in
{
  inherit ref;
  # Reason: loading a big image takes over a minute, so only do it once
  load = pkgs.writeShellScript "load-image" ''
    docker image inspect ${ref} > /dev/null 2>&1 || docker load -i ${file}
  '';
}
