# Bandit Linux: the laptop's desktop and user on the portable SSD "VinosData"
# (~/src/multitool-ssd/docs/ssd-plan.md). Boots on any x86_64 UEFI PC (Secure Boot off).
# No secrets on purpose: the disk can be lost, so no sops/age key, no sops-backed
# modules, no SSH keys. Tailscale only by interactive `tailscale up` later.
{
  config,
  lib,
  modulesPath,
  pkgs,
  ...
}: let
  system = ../../modules/system;
  # Prints "foreign" for a block device that is not on the disk holding BANDIT-ROOT.
  onSsd = pkgs.writeShellScript "bandit-on-ssd" ''
    # SSD not found: fail closed (treat the disk as foreign).
    root=$(${pkgs.coreutils}/bin/readlink -e /dev/disk/by-partlabel/BANDIT-ROOT) || { echo foreign; exit 0; }
    ssd=$(${pkgs.coreutils}/bin/basename "$(${pkgs.coreutils}/bin/readlink -f "/sys/class/block/''${root#/dev/}/..")")
    case "$1" in "$ssd" | "$ssd"[0-9]* | "$ssd"p[0-9]*) ;; *) echo foreign ;; esac
  '';
in {
  # Gast/spurlos (default boot entry): the PC's own disks are never mounted or written.
  # Zuhause (boot entry "Zuhause"): internal disks may be mounted, e.g. a game library.
  options.bandit.guest = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = "Hide and never touch the host PC's disks.";
  };

  imports = [
    # Broad initrd driver set (the installer ISO's), so the root disk is found on any PC.
    (modulesPath + "/profiles/all-hardware.nix")
    ../../modules/options.nix
    ../../modules/desktop
    ../../modules/home-manager.nix
    # modules/system without: sops.nix, secrets-workstation.nix, restic-peer-server.nix,
    # backup-peer.nix (secrets), lab-apply.nix, slayer-builder.nix, pc-admin (laptop keys),
    # tailnet-dns.nix (assumes a logged-in tailnet).
    (system + "/mcp.nix")
    (system + "/cli-tools.nix")
    (system + "/core.nix")
    (system + "/cachix.nix")
    (system + "/boot.nix")
    (system + "/hardening.nix")
    (system + "/network.nix")
    (system + "/firmware.nix")
    (system + "/users.nix")
    (system + "/health-check.nix")
  ];

  config = {
    networking.hostName = "bandit-linux";
    system.stateVersion = "25.11";

    # No password in the config: the install script sets it with `passwd` (mutable users).
    users.mutableUsers = lib.mkForce true;

    # ── Boot: own ESP on the SSD, GRUB at the removable path (no NVRAM writes on foreign PCs) ──
    boot.loader = {
      grub = {
        enable = true;
        device = "nodev";
        efiSupport = true;
        efiInstallAsRemovable = true;
        configurationLimit = 5;
        splashImage = lib.mkForce null;
      };
      efi.canTouchEfiVariables = false;
    };

    # ── Disk: LUKS2 partition (GPT name BANDIT-ROOT) → btrfs subvolumes, ESP by label ──
    boot.initrd.luks.devices.bandit.device = "/dev/disk/by-partlabel/BANDIT-ROOT";
    fileSystems = let
      subvol = name: {
        device = "/dev/mapper/bandit";
        fsType = "btrfs";
        options = ["subvol=${name}" "compress=zstd" "noatime"];
      };
    in {
      "/" = subvol "@";
      "/home" = subvol "@home";
      "/nix" = subvol "@nix";
      "/boot" = {
        device = "/dev/disk/by-label/BANDIT-ESP";
        fsType = "vfat";
        options = ["fmask=0077" "dmask=0077"];
      };
    };
    # exFAT/NTFS data partitions of the SSD (Ventoy) mount via udisks in the file manager.
    boot.supportedFilesystems = ["exfat" "ntfs"];

    # ── Hardware for any PC ──
    hardware = {
      enableRedistributableFirmware = true;
      cpu.amd.updateMicrocode = true;
      cpu.intel.updateMicrocode = true;
      # NVIDIA (slayerpc RTX 5070 = Blackwell needs the open modules; ram-live nvidia.nix).
      # On PCs without NVIDIA the modules just fail to load; amdgpu/i915 still drive the screen.
      nvidia = {
        open = true;
        package = config.boot.kernelPackages.nvidiaPackages.stable;
        modesetting.enable = true;
        nvidiaSettings = false;
      };
    };
    services.xserver.videoDrivers = ["modesetting" "nvidia"];

    # RTL8125D (slayerpc onboard LAN): in-tree r8169 drops every received packet.
    # softdep instead of ram-live's blacklist: r8125 loads first and claims 2.5G chips, r8169
    # still drives the 1G Realtek NICs of other PCs.
    # shortcut: not tested on real hardware; if r8169 still grabs the RTL8125, blacklist r8169.
    boot.extraModulePackages = [config.boot.kernelPackages.r8125];
    boot.extraModprobeConfig = "softdep r8169 pre: r8125";

    services = {
      upower.enable = true;
      # Interactive login only (`sudo tailscale up`), never an auth key on this disk.
      tailscale.enable = true;
    };

    programs.nix-ld.enable = true;
    # Read-only NVRAM listing for the hardware check (multitool-ssd test/hardware-check.sh).
    environment.systemPackages = [pkgs.efibootmgr];

    # Own lab key for the SSD (owner creates it, with passphrase; revocable on the lab on its own).
    # It lives in the LUKS home; a copy for Windows sits in the VeraCrypt store (ssd-plan.md).
    home-manager.users.${config.bandit.workstation.username}.programs.ssh.settings."bandit-lab bandit-lab-ts".IdentityFile =
      lib.mkForce "~/.ssh/ssd_bandit_lab";

    specialisation.zuhause.configuration = {
      bandit.guest = false;
      boot.loader.grub.configurationName = "Zuhause";
    };

    # No swap or partitions auto-found on any disk, no hibernation (it would need a swap target).
    boot.kernelParams = ["systemd.gpt_auto=0"];
    systemd.sleep.settings.Sleep = {
      AllowHibernation = "no";
      AllowHybridSleep = "no";
      AllowSuspendThenHibernate = "no";
    };

    # Guest mode: udisks ignores every disk that is not the SSD (no automount, no file-manager
    # entry, mounting needs root); no LVM activation, no firmware or SMART tools on host hardware.
    # dm-*/loop*/zram* stay visible: LUKS, VeraCrypt and ISO mounts use them.
    services.udev.extraRules = lib.mkIf config.bandit.guest ''
      SUBSYSTEM=="block", KERNEL!="dm-*|loop*|zram*|ram*", PROGRAM="${onSsd} %k", RESULT=="foreign", ENV{UDISKS_IGNORE}="1", ENV{UDISKS_AUTO}="0", ENV{UDISKS_SYSTEM}="1"
    '';
    # LVM stays enabled (its udev rules carry the device-mapper rules cryptsetup waits on);
    # only auto-activation of host volume groups is off.
    environment.etc."lvm/lvm.conf".text = lib.mkIf config.bandit.guest "activation/auto_activation_volume_list = [ ]";
    services.fwupd.enable = lib.mkIf config.bandit.guest (lib.mkForce false);
    services.smartd.enable = lib.mkIf config.bandit.guest (lib.mkForce false);
  };
}
