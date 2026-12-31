# otium-chat, the home's own Matrix client for encryption keys (chat/src/main.rs). Its tests start Synapse in Docker,
# which the Nix sandbox doesn't have, so they run with cargo test where Docker is.
{ lib, rustPlatform, pkg-config, sqlite, aws-lc }:
rustPlatform.buildRustPackage {
  pname = "otium-chat";
  version = "0.1.0";
  src = lib.fileset.toSource { root = ./.; fileset = lib.fileset.unions [ ./Cargo.toml ./Cargo.lock ./src ]; };
  cargoLock.lockFile = ./Cargo.lock;
  nativeBuildInputs = [ pkg-config ];
  # Reason: nixpkgs has aws-lc-sys link its aws-lc rather than build a copy of its own
  buildInputs = [ sqlite aws-lc ];
  doCheck = false;
  meta.mainProgram = "otium-chat";
}
