# Finds the server an address's mail lives on, by the authors of Himalaya. It isn't in nixpkgs.
{ fetchCrate, rustPlatform }:
rustPlatform.buildRustPackage rec {
  pname = "io-pim-discovery";
  version = "0.15.0";
  src = fetchCrate { inherit pname version; hash = "sha256-qoFqklB62Oj7iD5hmuSFwS7n6oBw0pl5hqIi7j2kOGI="; };
  cargoHash = "sha256-d99Y2c548XZckX2R5h/7oU6KQmwqMjUg06JnvX/DOO4=";
  buildFeatures = [ "cli" ];
  doCheck = false; # upstream's own
}
