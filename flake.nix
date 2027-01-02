{
  description = "bandit nixos config";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";

    home-manager = {
      url = "github:nix-community/home-manager/master";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nixvim = {
      url = "github:nix-community/nixvim";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Prebuilt weekly nix-index database: the shell's command-not-found handler and comma need it.
    nix-index-database = {
      url = "github:nix-community/nix-index-database";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    stylix = {
      url = "github:nix-community/stylix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Builds the bandit-linux test disk image (hosts/bandit-linux/vm-test.nix).
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nixos-hardware = {
      url = "github:NixOS/nixos-hardware";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    fzf-tab-source = {
      url = "github:Freed-Wu/fzf-tab-source";
      flake = false;
    };

    zsh-kimi-cli = {
      url = "github:MoonshotAI/zsh-kimi-cli";
      flake = false;
    };

    pdfreader-nvim = {
      url = "github:r-pletnev/pdfreader.nvim/v0.1.7";
      flake = false;
    };

    # Podman quadlet units as typed NixOS options (lab containers from phase 3 on).
    quadlet-nix.url = "github:SEIAROTg/quadlet-nix";

    # Paper and Velocity as NixOS services (phase 5; the Docker stack stays until the cutover).
    # Unofficial Nix packaging of Anthropic's official Linux .deb (beta; no nixpkgs package yet).
    claude-desktop = {
      url = "github:poeck/claude-desktop-nix-flake";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nix-minecraft = {
      url = "github:Infinidoge/nix-minecraft";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # The game and AI half (Minecraft, bots, Andy, the gaming PCs' tooling), split out 2026-10-12.
    # bandit-lab imports its modules (hosts/bandit-lab/default.nix); hosts, secrets and deployment stay here.
    bandit-craft = {
      url = "github:6FaNcY9/bandit-craft";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # The master/slave cluster (the lab's tunnels to the gaming PCs), private since 2026-12-07.
    bandit-cluster = {
      url = "git+ssh://git@github.com/6FaNcY9/bandit-cluster";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.sops-nix.follows = "sops-nix";
    };
  };

  outputs = {
    self,
    nixpkgs,
    home-manager,
    sops-nix,
    stylix,
    nixos-hardware,
    ...
  } @ inputs: let
    repoConfig = import ./lib/repository.nix {inherit (nixpkgs) lib;};
    inherit (repoConfig) system;
    pkgs = import nixpkgs {
      inherit system;
      config.allowUnfreePredicate = repoConfig.allowUnfreePredicate;
    };
    hmBackupCommand = pkgs.writeShellScript "home-manager-backup" ''
      set -euo pipefail

      target="$1"
      backup="$target.hm-backup"
      ${pkgs.coreutils}/bin/mv --backup=numbered --no-target-directory -- "$target" "$backup"
      printf 'Home Manager: moved %s to %s (older copies use .~N~ suffixes)\n' "$target" "$backup"
    '';
    sharedArgs = {inherit inputs repoConfig;};
    # The lab's module list; the lab-vm check boots the same list.
    labModules = [
      inputs.nixvim.nixosModules.nixvim
      sops-nix.nixosModules.sops
      ./hosts/bandit-lab
      ./modules/server
    ];
    securityLab = nixpkgs.lib.nixosSystem {
      inherit system;
      modules = [./labs/security];
    };
    securityLabOnline = securityLab.extendModules {
      modules = [{virtualisation.restrictNetwork = nixpkgs.lib.mkForce false;}];
    };

    hmBase = {
      useGlobalPkgs = true;
      useUserPackages = true;
      backupCommand = hmBackupCommand;
      extraSpecialArgs = sharedArgs;
    };
  in {
    nixosConfigurations = let
      laptopModules = tree: hm:
        [
          {nixpkgs.hostPlatform = system;}
          stylix.nixosModules.stylix
          nixos-hardware.nixosModules.framework-13-7040-amd
          sops-nix.nixosModules.sops
          ./hosts/bandit
        ]
        ++ tree
        ++ [
          home-manager.nixosModules.home-manager
          {home-manager = hm;}
        ];
      banditModules = laptopModules (import ./modules) hmBase;
    in {
      bandit = nixpkgs.lib.nixosSystem {
        specialArgs = sharedArgs;
        modules = banditModules;
      };

      bandit-ci = nixpkgs.lib.nixosSystem {
        specialArgs = sharedArgs;
        modules = banditModules ++ [{sops.validateSopsFiles = false;}];
      };

      bandit-lab = nixpkgs.lib.nixosSystem {
        specialArgs = sharedArgs;
        modules = labModules;
      };

      # Headless Raspberry Pi 3/4, aarch64 (hosts/bandit-pi); its SD image is packages.bandit-pi-sd.
      bandit-pi = nixpkgs.lib.nixosSystem {
        specialArgs = sharedArgs;
        modules = [sops-nix.nixosModules.sops ./hosts/bandit-pi];
      };

      # Bandit Linux: the laptop desktop on the portable SSD, without any secret (hosts/bandit-linux).
      bandit-linux = nixpkgs.lib.nixosSystem {
        specialArgs = sharedArgs;
        modules = [
          {nixpkgs.hostPlatform = system;}
          stylix.nixosModules.stylix
          ./hosts/bandit-linux
          home-manager.nixosModules.home-manager
          {home-manager = hmBase;}
        ];
      };

      # Test disk image: nix build .#nixosConfigurations.bandit-linux-vmtest.config.system.build.diskoImages
      bandit-linux-vmtest = self.nixosConfigurations.bandit-linux.extendModules {
        modules = [./hosts/bandit-linux/vm-test.nix];
      };
    };

    # The phone, as a standalone Home Manager host in a root chroot (hosts/pong).
    homeConfigurations."vino@pong" = let
      pkgsPhone = import nixpkgs {
        inherit (repoConfig.phone) system;
        config.allowUnfreePredicate = repoConfig.allowUnfreePredicate;
      };
    in
      home-manager.lib.homeManagerConfiguration {
        pkgs = pkgsPhone;
        extraSpecialArgs = {
          inherit inputs;
          # The same constants the laptop's user tree reads, with the phone's paths.
          bandit =
            repoConfig
            // {
              isPhone = true;
              workstation = repoConfig.workstation // {inherit (repoConfig.phone) username homeDirectory repoPath;};
            };
        };
        modules = [
          stylix.homeModules.stylix
          {stylix = repoConfig.mkStylixTheme pkgsPhone;}
          ./hosts/pong/home.nix
        ];
      };

    checks.${system} = let
      # The Minecraft contracts always evaluate the lab with the stack on, so they stay valid while
      # hosts/bandit-lab/default.nix has it switched off (minecraft = false).
      labWithMinecraft = let
        lab = self.nixosConfigurations.bandit-lab;
      in
        if lab.config.bandit-lab.minecraft.enable
        then lab.config
        else (lab.extendModules {modules = [./hosts/bandit-lab/minecraft.nix];}).config;
    in {
      security-lab-atomic = securityLab.config.system.build.atomicCheck;
      security-lab = let
        inherit (nixpkgs) lib;
        noSharedDirs = name: cfg:
          lib.assertMsg (cfg.config.virtualisation.sharedDirectories == {})
          "${name} must not share host directories with the VM";
      in
        assert noSharedDirs "security-lab" securityLab;
        assert noSharedDirs "security-lab-online" securityLabOnline;
          pkgs.runCommand "security-lab-compose-check" {
            nativeBuildInputs = [pkgs.docker-compose pkgs.gnugrep];
          } ''
            docker-compose -f ${./labs/security/stacks/bloodhound.yml} config --quiet
            docker-compose -f ${./labs/security/stacks/crapi.yml} config --quiet
            # Port contract with labs/security/default.nix labPorts
            # (8080 bloodhound, 8888 crapi gateway, 8025 mail UI): the VM
            # forwards exactly these host ports, so they must stay published.
            docker-compose -f ${./labs/security/stacks/bloodhound.yml} config | grep -q 'published: "8080"'
            docker-compose -f ${./labs/security/stacks/crapi.yml} config | grep -q 'published: "8888"'
            docker-compose -f ${./labs/security/stacks/crapi.yml} config | grep -q 'published: "8025"'
            touch "$out"
          '';
      lab-reliability = let
        lab = self.nixosConfigurations.bandit-lab.config;
      in
        assert nixpkgs.lib.assertMsg (builtins.elem "vaultwarden.service" lab.sops.templates."vaultwarden.env".restartUnits)
        "vaultwarden container must restart on sops secret rotation";
          import ./ci/lab-reliability.nix {inherit pkgs sops-nix;};
      lab-update = let
        inherit (nixpkgs) lib;
        updater =
          lib.findFirst (p: p.name or "" == "lab-update") (throw "lab-update package missing from bandit-lab systemPackages")
          self.nixosConfigurations.bandit-lab.config.environment.systemPackages;
        # The manual history-rewrite override and the approval of a Vaultwarden
        # change must never be reachable from a unit (timer or otherwise).
        # This is a lint (a wrapper script hides its text); the updater itself
        # also refuses both whenever INVOCATION_ID shows a systemd unit.
        unitText = svc:
          lib.concatStringsSep " " (
            lib.concatMap (k: map toString (lib.toList (svc.serviceConfig.${k} or [])))
            ["ExecStart" "ExecStartPre" "ExecStartPost" "ExecStop" "ExecStopPost" "ExecReload"]
            ++ map (k: toString (svc.${k} or "")) ["script" "preStart" "postStart" "preStop" "postStop" "reload"]
            ++ map toString (lib.toList (svc.scriptArgs or []))
          );
        labConfig = self.nixosConfigurations.bandit-lab.config;
        overrideUnits =
          lib.attrNames (lib.filterAttrs (_: svc: lib.hasInfix "--allow-non-ff" (unitText svc) || lib.hasInfix "lab-update approve" (unitText svc))
            (labConfig.systemd.services // labConfig.systemd.user.services));
      in
        assert nixpkgs.lib.assertMsg (overrideUnits == [])
        "units must not pass --allow-non-ff or approve to lab-update: ${toString overrideUnits}";
        # The build fetches the private bandit-cluster input over SSH as root (git+ssh, in the nix client).
        assert nixpkgs.lib.assertMsg (labConfig.programs.ssh.knownHosts ? "github.com"
          && lib.hasInfix "IdentityFile ${labConfig.sops.secrets.bandit-cluster-deploy-key.path}" labConfig.programs.ssh.extraConfig)
        "root on the lab must reach github.com with the bandit-cluster deploy key";
          pkgs.runCommand "lab-update-regressions" {
            nativeBuildInputs = [pkgs.python3 pkgs.git pkgs.bash pkgs.coreutils];
          } ''
            python3 ${./ci/test-lab-update.py} ${updater}/bin/lab-update
            touch "$out"
          '';

      repository =
        pkgs.runCommand "bandit-nix-repository-checks" {
          nativeBuildInputs = with pkgs; [alejandra deadnix statix];
          src = ./.;
        } ''
          cp -r "$src" source
          chmod -R u+w source
          cd source
          alejandra --check .
          deadnix --fail .
          statix check .
          bash ci/landkarte.sh
          touch "$out"
        '';

      sops-isolation = import ./ci/sops-isolation.nix {
        inherit pkgs;
        inherit (nixpkgs) lib;
        # With the stack on: its four lab.yaml keys stay in the file while Minecraft is switched off.
        hosts = {
          inherit (self.nixosConfigurations) bandit;
          bandit-lab.config = labWithMinecraft;
        };
      };

      lab-backup = import ./ci/lab-backup.nix {
        inherit pkgs;
        inherit (nixpkgs) lib;
        labOn =
          (self.nixosConfigurations.bandit-lab.extendModules {
            modules = [{bandit-lab.backups.enable = true;}];
          })
          .config;
        labOff =
          (self.nixosConfigurations.bandit-lab.extendModules {
            modules = [{bandit-lab.backups.enable = nixpkgs.lib.mkForce false;}];
          })
          .config;
      };

      backup-peer = import ./ci/backup-peer.nix {
        inherit pkgs repoConfig;
        inherit (nixpkgs) lib;
        hosts = {inherit (self.nixosConfigurations) bandit bandit-lab;};
      };

      lab-kernel = import ./ci/lab-kernel.nix {
        inherit pkgs;
        inherit (nixpkgs) lib;
        lab = self.nixosConfigurations.bandit-lab.config;
      };

      guest-report-test = import ./hosts/bandit-lab/services/guest-box/report-test.nix {inherit pkgs;};
      guest-debian-init-test = import ./hosts/bandit-lab/services/guest-box/debian-init-test.nix {inherit pkgs;};

      werbung-watch-test = import ./hosts/bandit-lab/services/werbung-watch/test.nix {inherit pkgs;};

      angie-watch-test = import ./hosts/bandit-lab/services/angie-watch/test.nix {inherit pkgs;};

      mrija-watch-test = import ./hosts/bandit-lab/services/mrija-watch/test.nix {inherit pkgs;};

      lab-guests = import ./ci/lab-guests.nix {
        inherit pkgs;
        inherit (nixpkgs) lib;
        lab = self.nixosConfigurations.bandit-lab.config;
      };

      lab-minecraft = import ./ci/lab-minecraft.nix {
        inherit pkgs repoConfig;
        craft = inputs.bandit-craft;
        inherit (nixpkgs) lib;
        lab = labWithMinecraft;
      };

      lab-mcbots = import ./ci/lab-mcbots.nix {
        inherit pkgs repoConfig;
        inherit (nixpkgs) lib;
        lab = labWithMinecraft;
      };

      lab-containers = import ./ci/lab-containers.nix {
        inherit pkgs repoConfig;
        inherit (nixpkgs) lib;
        lab = self.nixosConfigurations.bandit-lab.config;
        # Builds the lab with one extra module; the check uses it for its negative cases.
        extend = m: (self.nixosConfigurations.bandit-lab.extendModules {modules = [m];}).config;
        probe =
          (self.nixosConfigurations.bandit-lab.extendModules {
            modules = [
              {
                virtualisation.quadlet.containers = {
                  hardened.containerConfig.image = "docker.io/library/busybox:latest";
                  relaxed.containerConfig = {
                    image = "docker.io/library/busybox:latest";
                    readOnly = false;
                  };
                };
              }
            ];
          })
          .config;
      };

      lab-vm = import ./ci/lab-vm.nix {
        inherit pkgs;
        modules = labModules;
        specialArgs = sharedArgs;
      };

      # Paperless and services/firma with invented receipts: intake, proposals, login, warnings, restore.
      lab-firma = import ./ci/lab-firma.nix {inherit pkgs sops-nix repoConfig;};

      lab-surface = import ./ci/lab-surface.nix {
        inherit pkgs repoConfig;
        inherit (nixpkgs) lib;
        lab = self.nixosConfigurations.bandit-lab.config;
      };

      local-privilege = import ./ci/local-privilege.nix {
        inherit pkgs;
        inherit (nixpkgs) lib;
        hosts = {inherit (self.nixosConfigurations) bandit bandit-lab;};
      };

      theme-contract = import ./ci/theme-contract.nix {
        inherit pkgs repoConfig;
        inherit (nixpkgs) lib;
      };

      meldungen = import ./ci/meldungen.nix {
        inherit pkgs;
        inherit (nixpkgs) lib;
        bandit = self.nixosConfigurations.bandit-ci;
        user = repoConfig.workstation.username;
      };

      farben-vm = import ./ci/farben-vm.nix {
        inherit pkgs inputs;
        farbe = self.nixosConfigurations.bandit.config.home-manager.users.${repoConfig.workstation.username}.home.file.".local/bin/farbe".source;
      };

      desktop-vm = import ./ci/desktop-vm.nix {
        inherit pkgs inputs;
        bandit = self.nixosConfigurations.bandit-ci;
      };

      output-evaluation = let
        evaluatedPath = builtins.unsafeDiscardStringContext;
      in
        pkgs.writeText "bandit-nix-output-evaluation.json" (builtins.toJSON {
          bandit = evaluatedPath self.nixosConfigurations.bandit.config.system.build.toplevel.drvPath;
          bandit-ci = evaluatedPath self.nixosConfigurations.bandit-ci.config.system.build.toplevel.drvPath;
          bandit-lab = evaluatedPath self.nixosConfigurations.bandit-lab.config.system.build.toplevel.drvPath;
          bandit-linux = evaluatedPath self.nixosConfigurations.bandit-linux.config.system.build.toplevel.drvPath;
          bandit-pi = evaluatedPath self.nixosConfigurations.bandit-pi.config.system.build.toplevel.drvPath;
          home = evaluatedPath self.nixosConfigurations.bandit.config.home-manager.users.${repoConfig.workstation.username}.home.activationPackage.drvPath;
        });

      home-manager-backup = pkgs.runCommand "home-manager-backup-check" {} ''
        mkdir work
        printf first > work/config
        ${hmBackupCommand} work/config
        printf second > work/config
        ${hmBackupCommand} work/config
        test "$(cat work/config.hm-backup)" = second
        test "$(cat work/config.hm-backup.~1~)" = first

        mkdir work/source-dir work/source-dir.hm-backup
        printf source > work/source-dir/file
        printf prior > work/source-dir.hm-backup/file
        ${hmBackupCommand} work/source-dir
        test "$(cat work/source-dir.hm-backup/file)" = source
        test "$(cat work/source-dir.hm-backup.~1~/file)" = prior
        touch "$out"
      '';

      # tools/wt against throw-away repos (new, list, sweep, restore); the test looks for wt next to itself.
      wt = pkgs.runCommand "wt-test" {nativeBuildInputs = [pkgs.git];} ''
        cp ${./tools/wt} wt
        cp ${./tools/wt.test.sh} wt.test.sh
        bash wt.test.sh
        touch "$out"
      '';

      # tools/mc against a throw-away repo, a fake lab and the real liefern (both next to the test).
      mc = pkgs.runCommand "mc-test" {nativeBuildInputs = [pkgs.git];} ''
        cp ${./tools/mc} mc
        cp ${./tools/liefern} liefern
        cp ${./tools/mc.test.sh} mc.test.sh
        bash mc.test.sh
        touch "$out"
      '';

      # tools/pult.py with fake bm/idee/mc/liefern/wt; the test also checks docs/steuerpult.md names every command.
      pult = pkgs.runCommand "pult-test" {nativeBuildInputs = [pkgs.python3];} ''
        mkdir tools docs
        cp ${./tools/pult.py} tools/pult.py
        cp ${./tools/pult.test.sh} tools/pult.test.sh
        cp ${./docs/steuerpult.md} docs/steuerpult.md
        bash tools/pult.test.sh
        touch "$out"
      '';

      # The owner's tool registry (tools/werkzeuge.txt): every ~/.local/bin entry known, every hilfe=ok tool's --hilfe runs.
      werkzeuge = let
        laptop = self.nixosConfigurations.bandit.config;
        hm = laptop.home-manager.users.${repoConfig.workstation.username};
      in
        import ./ci/werkzeuge.nix {
          inherit pkgs;
          inherit (nixpkgs) lib;
          homeFiles = hm.home.file;
          packages = laptop.environment.systemPackages ++ hm.home.packages;
        };

      # Arrangements, settings and wallpapers of the laptop's desktop (kacheln.lua, tools/schreibtisch).
      inherit (import ./ci/schreibtisch-tests.nix {
        inherit pkgs;
        hm = self.nixosConfigurations.bandit.config.home-manager.users.${repoConfig.workstation.username};
      }) test-kacheln test-schreibtisch;

      dotdir-tools = import ./ci/dotdir-tools.nix {
        inherit pkgs;
        inherit (nixpkgs) lib;
        # The laptop's HM tree (modules/user), not the standalone home/ output.
        homePackages = self.nixosConfigurations.bandit.config.home-manager.users.${repoConfig.workstation.username}.home.packages;
      };

      # The shell and Python test scripts (tools/, host services, pkgs/pkt).
      inherit
        (import ./ci/script-tests.nix {
          inherit pkgs;
          hyprCockpit = self.nixosConfigurations.bandit.config.home-manager.users.${repoConfig.workstation.username}.home.file.".local/bin/hypr-cockpit".source;
          cockpit = self.nixosConfigurations.bandit.config.home-manager.users.${repoConfig.workstation.username}.home.file.".local/bin/cockpit".source;
          hmScript = name: self.nixosConfigurations.bandit.config.home-manager.users.${repoConfig.workstation.username}.home.file.".local/bin/${name}".source;
          tmuxConf = self.nixosConfigurations.bandit.config.home-manager.users.${repoConfig.workstation.username}.xdg.configFile."tmux/tmux.conf".source;
        })
        test-ship-claude
        test-memory-save
        test-firma
        test-bm
        test-gedaechtnis
        test-uebergangsplatte
        test-dns-guard
        test-zsh-compinit
        test-lage
        test-liefern
        test-aufraeumen
        test-arbeit
        test-arbeit-messen
        test-tmux-conf
        test-gleich
        test-tmux-leiste
        test-wie
        test-los
        test-tafel
        test-farbe
        test-palette
        test-kdeconnect-bild
        test-launcher
        test-waybar
        test-leiste
        test-bnet
        test-auslagern
        test-auslagern-gate
        test-hypr-cockpit
        test-cockpit
        test-netwatch
        test-aiia-stats
        test-aiia-deploy-gate
        test-aiia-deploy-root
        test-memory-mirror
        test-lagebericht
        test-schlange
        test-memory-index
        test-memory-summarise
        test-memory-ui
        test-bandit-hack
        test-hack-browser
        test-bnet-router
        test-pong-api
        test-pkt
        test-bt-log
        test-sysmenu
        test-mc-archive
        test-ki
        test-lage-zeile
        test-werkbank
        ;
    };

    formatter.${system} = pkgs.alejandra;
    apps.${system} = {
      mcbots = {
        type = "app";
        program = nixpkgs.lib.getExe self.packages.${system}.mcbots;
      };
      mcbots-worker = {
        type = "app";
        program = nixpkgs.lib.getExe self.packages.${system}.mcbots-worker;
      };
    };
    packages.${system} = {
      inherit (pkgs) cachix vulnix;
      # The desktop shell in a cage: nix run .#desktop-probe -- foto
      desktop-probe = pkgs.callPackage ./pkgs/desktop-probe {};
      mcbots = pkgs.callPackage "${inputs.bandit-craft}/hosts/bandit-lab/services/mcbots/package.nix" {};
      mcbots-worker = pkgs.callPackage "${inputs.bandit-craft}/hosts/bandit-lab/services/mcbots/worker.nix" {
        inherit repoConfig;
        inherit (self.packages.${system}) mcbots;
      };
      security-lab = securityLab.config.system.build.vm;
      security-lab-online = securityLabOnline.config.system.build.vm;
      # aarch64 image; builds only where aarch64 is emulated (bandit-lab's boot.binfmt).
      bandit-pi-sd = self.nixosConfigurations.bandit-pi.config.system.build.sdImage;
    };
  };
}
