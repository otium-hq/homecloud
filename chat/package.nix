# otium-chat, the home's own Matrix client for encryption keys (chat/src/main.rs), or with phone = true
# otium-chat-phone, the test phone only the tests use (chat/src/bin/phone). Their tests start Synapse in Docker,
# which the Nix sandbox doesn't have, so they run with cargo test where Docker is.
{ lib, rustPlatform, pkg-config, sqlite, aws-lc, phone ? false }:
let name = if phone then "otium-chat-phone" else "otium-chat"; in
rustPlatform.buildRustPackage {
  pname = name;
  version = "0.1.0";
  src = lib.fileset.toSource { root = ./.; fileset = lib.fileset.unions [ ./Cargo.toml ./Cargo.lock ./src ]; };
  cargoLock.lockFile = ./Cargo.lock;
  buildFeatures = lib.optional phone "phone";
  # Reason: with the feature on, cargo would build both programs into one package
  cargoBuildFlags = [ "--bin" name ];
  nativeBuildInputs = [ pkg-config ];
  # Reason: nixpkgs has aws-lc-sys link its aws-lc rather than build a copy of its own
  buildInputs = [ sqlite aws-lc ];
  doCheck = false;
  meta.mainProgram = name;
}
