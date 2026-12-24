#!/usr/bin/env bash
# The spare key for updates, made by the owner on their own machine and kept away from every server.
# spare-key.sh          make one: shows the private line once, and the two public lines that every home trusts
# spare-key.sh use DIR  only if the everyday keys are lost: turn the private line, on stdin, back into key files in DIR
# Making one writes nothing to disk. One line is enough for both signatures, because Nix's and the release file's are
# both ed25519, and the two never sign text that looks alike.
set -euo pipefail
name=otium-spare-1

pem() { # a private line as an openssl key; the numbers say "ed25519, 32 bytes follow"
  { printf '\x30\x2e\x02\x01\x00\x30\x05\x06\x03\x2b\x65\x70\x04\x22\x04\x20'; base64 -d <<< "$1"; } | openssl pkey -inform DER
}
public() { pem "$1" | openssl pkey -pubout -outform DER | tail -c 32; }

case ${1:-make} in
  make)
    private=$(openssl rand -base64 32)
    echo "PRIVATE. Keep this line in your password manager or on paper. It isn't shown again:"
    echo
    echo "  $private"
    echo
    echo "PUBLIC. Send us these two lines:"
    echo
    echo "  $name:$(public "$private" | base64)"
    echo "  ssh-ed25519 $({ printf '\0\0\0\x0bssh-ed25519\0\0\0\x20'; public "$private"; } | base64 -w 0)"
    ;;
  use)
    umask 077
    read -r private
    pem "$private" > "$2/release"
    ssh-keygen -y -f "$2/release" > "$2/release.pub" # signing needs it beside the private one
    echo "$name:$({ base64 -d <<< "$private"; public "$private"; } | base64 -w 0)" > "$2/cache"
    ;;
esac
