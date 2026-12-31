# homecloud: the home server's generic NixOS image and the tests that prove it.
{
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
  # The agents' words: who they are and how they work. flake.lock says which version a home gets
  inputs.agents = { url = "gitlab:otium-hq/agents"; flake = false; };

  # Reason: one commit on purpose. It keeps only the newest OpenWrt of each series, so a newer one can drop ours (router/images.nix)
  inputs.openwrt-imagebuilder = { url = "github:astro/nix-openwrt-imagebuilder/675c3b3e0aaf9030e2cb32b286a61867501d3aa1"; inputs.nixpkgs.follows = "nixpkgs"; };

  outputs = { self, nixpkgs, agents, openwrt-imagebuilder, ... }:
    let
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
      routers = import ./router/images.nix { inherit pkgs; imagebuilder = openwrt-imagebuilder; };
    in
    {
      # Every service, without disks, users or sshd: the tower imports this too
      nixosModules.server.imports = [ { otium.workspaces = agents; } ./server/agents.nix ./server/backup-door.nix ./server/caddy.nix ./server/code-page.nix ./server/element.nix ./server/immich.nix ./server/ntfy.nix ./server/openclaw.nix ./server/owner-accounts.nix ./server/paperless.nix ./server/radicale.nix ./server/sign-out.nix ./server/signup.nix ./server/start-page.nix ./server/synapse.nix ./server/values.nix ./server/vault-extension.nix ./server/vaultwarden.nix ./server/wger-food.nix ./server/wger.nix ];

      # What a home gets: every service, on its own disk, with the wired port (whatever slot it sits in) as its network
      nixosModules.home = {
        imports = [ ./server/image.nix ./router/claim.nix self.nixosModules.server ];
        otium.lanInterface = "en+";
        otium.router.enable = true;
      };

      nixosConfigurations.server = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [ self.nixosModules.home ];
      };
      packages.x86_64-linux.image = self.nixosConfigurations.server.config.system.build.image;
      packages.x86_64-linux.router-bt8 = routers.asus_zenwifi-bt8;
      packages.x86_64-linux.router-flint2 = routers.glinet_gl-mt6000;
      packages.x86_64-linux.router-openwrt-one = routers.openwrt_one;
      packages.x86_64-linux.otium-chat = pkgs.callPackage ./chat/package.nix { };
      packages.x86_64-linux.otium-chat-phone = pkgs.callPackage ./chat/package.nix { phone = true; };
      packages.x86_64-linux.check-home = pkgs.callPackage ./server/check-home.nix { users = self.nixosConfigurations.server.config.users.users; };
      # What CI runs on every push: each check below that starts no virtual machine
      packages.x86_64-linux.quick-checks = pkgs.linkFarm "quick-checks" (nixpkgs.lib.filterAttrs (_: check: !(check ? driver)) self.checks.x86_64-linux);
      checks.x86_64-linux.router = pkgs.testers.runNixOSTest (import ./router/test.nix routers);
      checks.x86_64-linux.router-update = pkgs.testers.runNixOSTest (import ./router/test-update.nix routers);
      checks.x86_64-linux.backup = pkgs.testers.runNixOSTest ./tests/backup.nix;
      checks.x86_64-linux.backup-drive = pkgs.testers.runNixOSTest ./tests/backup-drive.nix;
      checks.x86_64-linux.agent-door = pkgs.testers.runNixOSTest (import ./tests/agent-door.nix agents);
      checks.x86_64-linux.agents = pkgs.testers.runNixOSTest (import ./tests/agents.nix agents);
      checks.x86_64-linux.agent-keys = pkgs.testers.runNixOSTest (import ./tests/agent-keys.nix agents);
      checks.x86_64-linux.chat-power-cut = pkgs.testers.runNixOSTest (import ./tests/chat-power-cut.nix agents);
      checks.x86_64-linux.backup-page = pkgs.testers.runNixOSTest ./tests/backup-page.nix;
      checks.x86_64-linux.browser-page = pkgs.testers.runNixOSTest ./tests/browser-page.nix;
      checks.x86_64-linux.backup-ssh = pkgs.testers.runNixOSTest ./tests/backup-ssh.nix;
      checks.x86_64-linux.values = pkgs.testers.runNixOSTest ./tests/values.nix;
      checks.x86_64-linux.caddy = pkgs.testers.runNixOSTest ./tests/caddy.nix;
      checks.x86_64-linux.ntfy = pkgs.testers.runNixOSTest ./tests/ntfy.nix;
      checks.x86_64-linux.openclaw = pkgs.testers.runNixOSTest ./tests/openclaw.nix;
      checks.x86_64-linux.load-image = pkgs.testers.runNixOSTest ./tests/load-image.nix;
      checks.x86_64-linux.signup = pkgs.testers.runNixOSTest ./tests/signup.nix;
      checks.x86_64-linux.wger-page = pkgs.testers.runNixOSTest ./tests/wger-page.nix;
      checks.x86_64-linux.update = pkgs.testers.runNixOSTest (import ./tests/update.nix agents);
      checks.x86_64-linux.update-hang = pkgs.testers.runNixOSTest ./tests/update-hang.nix;
      checks.x86_64-linux.update-broken = pkgs.testers.runNixOSTest ./tests/update-broken.nix;
      checks.x86_64-linux.update-lost-phone = pkgs.testers.runNixOSTest ./tests/update-lost-phone.nix;
      checks.x86_64-linux.update-keys = pkgs.testers.runNixOSTest ./tests/update-keys.nix;
      # Every script and unit of a home, built with its own checks. Quick, because the apps' images are empty here
      checks.x86_64-linux.scripts = (self.nixosConfigurations.server.extendModules {
        modules = [ { nixpkgs.overlays = [ (_: old: { dockerTools = old.dockerTools // { pullImage = _: old.emptyFile; }; }) ]; } ];
      }).config.system.build.etc;
      checks.x86_64-linux.photo-words = pkgs.runCommand "photo-words" { nativeBuildInputs = [ pkgs.jq ]; } "cd ${./.}\nbash tests/photo-words.sh\ntouch $out";
      checks.x86_64-linux.spanish = pkgs.runCommand "spanish" { } "cd ${./.}\nbash tests/spanish.sh\ntouch $out";
      checks.x86_64-linux.update-choice = pkgs.runCommand "update-choice"
        {
          nativeBuildInputs = [ pkgs.nix pkgs.openssh pkgs.openssl (pkgs.callPackage ./server/update-choice.nix { }) ];
          SPARE_KEY = ./release/spare-key.sh;
          NIX_CONFIG = "experimental-features = nix-command";
          NIX_STATE_DIR = "/tmp";
        }
        "set -e\n${builtins.readFile ./tests/update-choice.sh}\ntouch $out";
      checks.x86_64-linux.signup-unit = pkgs.runCommand "signup-unit" {
        nativeBuildInputs = [ (pkgs.python3.withPackages (p: [ p.fastapi p.httpx p.pytest p.segno p.uvicorn ])) ];
      } "cd ${./signup} && pytest -q -p no:cacheprovider && touch $out";
      checks.x86_64-linux.first-words = pkgs.runCommand "first-words" { nativeBuildInputs = [ pkgs.jq ]; } "cd ${self} && bash tests/first-words.sh ${agents} && touch $out";
      checks.x86_64-linux.home-time = pkgs.runCommand "home-time" { nativeBuildInputs = [ pkgs.nodejs ]; } "node --test ${./server/home-time-plugin}/*.test.js && touch $out";
      checks.x86_64-linux.number-first = pkgs.runCommand "number-first" { nativeBuildInputs = [ pkgs.nodejs ]; } "node --test ${./server/number-first-plugin}/*.test.js && touch $out";
      checks.x86_64-linux.taken = pkgs.runCommand "taken" { nativeBuildInputs = [ pkgs.nodejs ]; } "node --test ${./server/taken-plugin}/*.test.js && touch $out";
      checks.x86_64-linux.element = pkgs.testers.runNixOSTest ./tests/element.nix;
      checks.x86_64-linux.synapse = pkgs.testers.runNixOSTest ./tests/synapse.nix;
      checks.x86_64-linux.code-page = pkgs.testers.runNixOSTest ./tests/code-page.nix;
      checks.x86_64-linux.home = pkgs.testers.runNixOSTest (import ./tests/home-boot.nix self.nixosModules.home);
      checks.x86_64-linux.postgres = pkgs.testers.runNixOSTest ./tests/postgres.nix;
      checks.x86_64-linux.paperless = pkgs.testers.runNixOSTest ./tests/paperless.nix;
      checks.x86_64-linux.wger = pkgs.testers.runNixOSTest ./tests/wger.nix;
      checks.x86_64-linux.immich = pkgs.testers.runNixOSTest ./tests/immich.nix;
      checks.x86_64-linux.vault = pkgs.testers.runNixOSTest ./tests/vault.nix;
      checks.x86_64-linux.vault-browser = pkgs.testers.runNixOSTest ./tests/vault-browser.nix;
      checks.x86_64-linux.photo-backup = pkgs.testers.runNixOSTest ./tests/photo-backup.nix;
      checks.x86_64-linux.radicale = pkgs.testers.runNixOSTest ./tests/radicale.nix;
      checks.x86_64-linux.sign-out = pkgs.testers.runNixOSTest ./tests/sign-out.nix;
      checks.x86_64-linux.image = pkgs.testers.runNixOSTest ./tests/image.nix;
    };
}
