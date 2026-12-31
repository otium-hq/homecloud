#!/usr/bin/env bash
# Takes upstream's package lists as they are right now: writes their new checksums into this folder's files.
# Reason: OpenWrt rebuilds a release's packages almost daily and deletes the old ones, so a checksum from last week can't be
# downloaded any more. Run it on purpose, build, test, and keep the build's inputs (readme.md)
set -euo pipefail
cd "$(dirname "$0")"

tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT
grep -rhoE --include='*.nix' 'https://[^"]+(sha256sums|packages\.adb|profiles\.json)' . | sort -u | while read -r url; do
  curl -sfL --retry 3 --max-time 60 -o "$tmp" "$url"
  hash=sha256-$(openssl dgst -sha256 -binary "$tmp" | base64)
  # In every block the hash comes first, then the name, then the url
  grep -rlF --include='*.nix' "\"$url\"" . | xargs perl -0pi -e "s|hash = \"[^\"]*\";(\s*name = \"[^\"]*\";\s*url = \"\Q$url\E\")|hash = \"$hash\";\$1|g"
done
