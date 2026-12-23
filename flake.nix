# homecloud: the home server's generic NixOS image and the tests that prove it.
{
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";

  outputs = { self, nixpkgs, ... }:
    let
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
    in
    {
      # Every service, without disks, users or sshd: the tower imports this too
      nixosModules.server.imports = [ ./server/caddy.nix ./server/ntfy.nix ./server/openclaw.nix ./server/values.nix ];

      nixosConfigurations.server = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [ ./server/image.nix self.nixosModules.server ];
      };
      packages.x86_64-linux.image = self.nixosConfigurations.server.config.system.build.image;
      packages.x86_64-linux.check-home = pkgs.callPackage ./server/check-home.nix { };
      checks.x86_64-linux.values = pkgs.testers.runNixOSTest ./tests/values.nix;
      checks.x86_64-linux.caddy = pkgs.testers.runNixOSTest ./tests/caddy.nix;
      checks.x86_64-linux.ntfy = pkgs.testers.runNixOSTest ./tests/ntfy.nix;
      checks.x86_64-linux.openclaw = pkgs.testers.runNixOSTest ./tests/openclaw.nix;
      checks.x86_64-linux.image = pkgs.testers.runNixOSTest ./tests/image.nix;
    };
}
