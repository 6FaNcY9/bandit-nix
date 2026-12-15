# bandit-pi: headless Raspberry Pi 3/4 (aarch64) on a 3.6 GB microSD, LAN-only for now.
# Image (built on bandit-lab, which emulates aarch64): nix build .#bandit-pi-sd
# Later it takes over DNS (blocky), Samba and restic-rest-server from bandit-lab.
{
  lib,
  modulesPath,
  pkgs,
  repoConfig,
  ...
}: let
  user = repoConfig.workstation.username;
in {
  # The generic aarch64 image boots both the Pi 3 and the Pi 4.
  imports = [
    "${modulesPath}/installer/sd-card/sd-image-aarch64.nix"
    ./dns.nix
    ./tailscale.nix
    ../../modules/server/tmux.nix
  ];
  # Its installer-tools profile (vim, testdisk, zfs and other filesystems) does not fit the card.
  disabledModules = ["profiles/base.nix"];

  nixpkgs.hostPlatform = "aarch64-linux";
  sdImage.compressImage = false;

  boot.loader.generic-extlinux-compatible.configurationLimit = 2;

  networking = {
    hostName = "bandit-pi";
    useDHCP = true;
  };

  services = {
    # Reachable as bandit-pi.local.
    avahi = {
      enable = true;
      nssmdns4 = true;
      settings.publish = {
        disable-publishing = false;
        publish-addresses = true;
      };
    };

    openssh = {
      enable = true;
      settings = {
        PasswordAuthentication = false;
        KbdInteractiveAuthentication = false;
        PermitRootLogin = "no";
      };
    };
  };

  users = {
    mutableUsers = false;
    users.${user} = {
      isNormalUser = true;
      extraGroups = ["wheel"];
      openssh.authorizedKeys.keys = import ../bandit-lab/authorized-keys.nix;
    };
  };
  # No sops on the Pi yet, so the user has no password; login is key-only and the user is a
  # trusted Nix user (root-equivalent) anyway, so a sudo password would protect nothing.
  security.sudo.wheelNeedsPassword = false;

  # Small card: no docs, deduplicated store, weekly GC.
  documentation.enable = false;
  # No perl/rsync/strace by default, no nixpkgs source copy for the registry and NIX_PATH.
  environment.defaultPackages = [];
  # nixos-rebuild & co. (python3 + perl); the lab deploys with --target-host, which needs none of them here.
  system.disableInstallerTools = true;
  nixpkgs.flake = {
    setNixPath = false;
    setFlakeRegistry = false;
  };
  # all-hardware.nix pulls in the full linux-firmware; the Pi only needs its Broadcom wifi/bt
  # blobs (wired ethernet needs none, the boot firmware lives on the FAT partition).
  hardware.enableRedistributableFirmware = lib.mkForce false;
  hardware.firmware = [pkgs.raspberrypiWirelessFirmware];
  nix = {
    settings = {
      experimental-features = ["nix-command" "flakes"];
      auto-optimise-store = true;
      # The lab pushes closures here (nixos-rebuild --target-host).
      trusted-users = ["root" user];
    };
    gc = {
      automatic = true;
      dates = "weekly";
      options = "--delete-older-than 7d";
    };
  };

  system.stateVersion = "27.05";
}
