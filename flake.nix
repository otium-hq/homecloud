# homecloud: the home server's generic NixOS image and the tests that prove it.
{
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";

  outputs = { self, nixpkgs, ... }:
    let
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
    in
    {
      nixosConfigurations.server = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [ ./server/image.nix ];
      };
      packages.x86_64-linux.image = self.nixosConfigurations.server.config.system.build.image;
      checks.x86_64-linux.image = pkgs.testers.runNixOSTest ./tests/image.nix;
    };
}
