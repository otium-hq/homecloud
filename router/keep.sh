#!/usr/bin/env bash
# Keeps a shipped image, and every OpenWrt file it was built from, safe from Nix's garbage collection.
# usage: keep.sh FLAKE#router-bt8 FOLDER [nix options, like --store PATH]
# Reason: OpenWrt deletes a package within days, and without it the image can't be built again
set -euo pipefail
image=$1 folder=$2
shift 2
mkdir -p "$folder/downloads"
nix build --out-link "$folder/image" "$@" "$image"

build=$(mktemp)
trap 'rm -f "$build"' EXIT
nix derivation show --recursive "$@" "$image" > "$build"
# Only OpenWrt's: everything else (compilers, tools) stays available from nixpkgs
mapfile -t downloads < <(nix eval --raw --impure --expr "with builtins; let
    shown = fromJSON (readFile \"$build\");
    all = shown.derivations or shown;
    ours = name: all.\${name}.outputs.out ? hash && match \".*downloads[.]openwrt[.]org.*\" (toJSON all.\${name}) != null;
  in concatStringsSep \"\n\" (map (name: \"/nix/store/\${baseNameOf name}^out\") (filter ours (attrNames all)))")
[ "${#downloads[@]}" -gt 100 ] || { echo "found only ${#downloads[@]} downloads, that can't be all of them" >&2; exit 1; }
nix build --out-link "$folder/downloads/file" "$@" "${downloads[@]}"
echo "kept the image and ${#downloads[@]} downloads in $folder"
