# Run `nixos-generate-config` on bandit-lab and replace device paths with
# stable /dev/disk/by-uuid or /dev/disk/by-partuuid entries before installing.
#
# Confirmed Windows layout on the 4 TB Corsair MP600 PRO NVMe:
#   /dev/nvme0n1p1  100 MiB  EFI System Partition
#   /dev/nvme0n1p2   16 MiB  Microsoft Reserved - do not use for NixOS
#   /dev/nvme0n1p3  1.3 TiB  Windows C: - do not use for NixOS
#   /dev/nvme0n1p4  538 MiB  Windows Recovery
#   /dev/nvme0n1p5  2.7 TiB  NixOS target, format as BTRFS
{
  config,
  lib,
  modulesPath,
  pkgs,
  ...
}: let
  rootDev = "/dev/disk/by-uuid/620b7a32-8630-41f6-9d7b-8d694abdaa38";
  btrfsDefaults = ["subvol=@" "noatime" "compress=zstd" "space_cache=v2" "discard=async"];
  btrfsSubvol = subvol: {
    device = rootDev;
    fsType = "btrfs";
    options = ["subvol=${subvol}" "noatime" "compress=zstd" "space_cache=v2" "discard=async"];
  };
in {
  imports = [
    (modulesPath + "/installer/scan/not-detected.nix")
  ];

  boot = {
    # ── Boot ────────────────────────────────────────────────────────────────
    # GRUB + separate /efi mount: kernels/initrds go to BTRFS (unlimited),
    # only the ~2 MB GRUB EFI binary lands on the 100 MiB Windows-shared ESP.
    loader = {
      grub = {
        enable = true;
        device = "nodev";
        efiSupport = true;
        useOSProber = false;
        configurationLimit = 10;
      };
      efi = {
        canTouchEfiVariables = true;
        efiSysMountPoint = "/efi";
      };
    };

    # ── Kernel ──────────────────────────────────────────────────────────────
    # The default (LTS) kernel, not nixos/boot.nix's linuxPackages_latest: the
    # lab combines an out-of-tree NVIDIA driver with unattended updates, and
    # `switch` never loads a new kernel, so a kernel/driver mismatch would only
    # show up at the next reboot. LTS moves slowly and nixpkgs builds the driver
    # against it first. ci/lab-kernel.nix enforces this.
    kernelPackages = lib.mkForce pkgs.linuxPackages;

    # ── CPU ─────────────────────────────────────────────────────────────────
    kernelModules = ["kvm-intel"];
  };

  hardware = {
    cpu.intel.updateMicrocode = true;

    # ── GPU — NVIDIA GeForce RTX 4090 Laptop ───────────────────────────────
    graphics = {
      enable = true;
      enable32Bit = true;
    };

    nvidia = {
      # Runs without a graphical session, but that is not the same as having no
      # display: the built-in eDP panel is wired to this GPU, which is the only
      # DRM device on the host (there is no usable iGPU). It drives the local
      # console, so modesetting must stay enabled — turning it off strips KMS
      # from the sole driver for that panel.
      modesetting.enable = true;
      # NVIDIA's open kernel modules (decision D8, 2026-10-06): recommended by
      # NVIDIA for Turing and newer, which includes the RTX 4090 Laptop. Needs a
      # reboot to take effect; the previous generation stays in the boot menu.
      open = true;
      nvidiaSettings = false; # no graphical session — settings GUI is dead weight
      package = config.boot.kernelPackages.nvidiaPackages.stable;
      powerManagement.enable = false; # server: no suspend/resume; use nvidia-persistenced instead
      powerManagement.finegrained = false;
      nvidiaPersistenced = true;
    };
  };

  # NixOS' NVIDIA module keys off this option even with no X server running; keep X disabled in server.nix.
  services.xserver.videoDrivers = ["nvidia"];

  # Only the internal NVMe: the SanDisk Extreme's ASMedia bridge hangs ~60 s on smartd's NVMe
  # passthrough (UAS abort + USB reset), smartd misses its start timeout and every switch fails.
  # USB disks come and go, and a listed device that is missing would also stop smartd.
  # shortcut: Seagate HDD not watched yet; add it (by-id, "-d sat -d removable -n standby,q")
  # once `smartctl -d sat -i -n standby` on the lab returns in seconds without USB resets.
  services.smartd = {
    autodetect = false;
    devices = [
      {device = "/dev/disk/by-id/nvme-Corsair_MP600_PRO_A5KUB337003WDU";}
    ];
  };

  # Use the current runtime path and avoid systemd's legacy /var/run warning.
  systemd.services.nvidia-persistenced.serviceConfig.PIDFile = lib.mkForce "/run/nvidia-persistenced/nvidia-persistenced.pid";

  # GPU power cap against overheating (2026-12-04): 80 W of 150 W default (allowed 5-175 W).
  systemd.services.gpu-power-cap = {
    description = "Lock NVIDIA GPU graphics clock to 210-1800 MHz to keep it cool";
    wantedBy = ["multi-user.target"];
    after = ["nvidia-persistenced.service"];
    requires = ["nvidia-persistenced.service"];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      # -pl is not supported on this laptop GPU; -lgc is. nvidia-smi can print
      # "not supported" and still exit 0, so fail unless it confirms the lock.
      ExecStart = pkgs.writeShellScript "gpu-clock-lock" ''
        out=$(${config.hardware.nvidia.package.bin}/bin/nvidia-smi -lgc 210,1800 2>&1)
        rc=$?
        echo "$out"
        [ "$rc" -eq 0 ] && echo "$out" | ${pkgs.gnugrep}/bin/grep -q "clocks set to"
      '';
    };
  };

  environment.systemPackages = with pkgs; [
    nvtopPackages.nvidia
    smartmontools # smartctl for the owner; smartd only logs problems
  ];

  # ── Filesystems — BTRFS with subvolumes ──────────────────────────────────
  # Before installing: mkfs.btrfs /dev/nvme0n1p5 then mount and create subvols:
  #   btrfs subvolume create @
  #   btrfs subvolume create @home
  #   btrfs subvolume create @nix
  #   btrfs subvolume create @log
  #   btrfs subvolume create @snapshots
  fileSystems = {
    "/" = {
      device = rootDev;
      fsType = "btrfs";
      options = btrfsDefaults;
    };
    "/home" = btrfsSubvol "@home";
    "/nix" = btrfsSubvol "@nix";
    "/var/log" = (btrfsSubvol "@log") // {neededForBoot = true;};
    "/.snapshots" = btrfsSubvol "@snapshots";
    "/efi" = {
      device = "/dev/disk/by-uuid/C625-99B7";
      fsType = "vfat";
      options = ["fmask=0077" "dmask=0077"];
    };
    # Owner's 2 TB SanDisk Extreme SSD (USB, exFAT, music production data).
    # exFAT has no owners: map everything to vino (uid 1000, group users).
    # Automount + nofail: a missing disk never blocks boot.
    "/srv/extreme" = {
      device = "/dev/disk/by-uuid/E865-E971";
      fsType = "exfat";
      noCheck = true; # no automatic fsck repair on the owner's data
      options = [
        "uid=1000"
        "gid=100"
        "fmask=0133"
        "dmask=0022"
        "nofail"
        "x-systemd.automount"
        "x-systemd.device-timeout=10s"
      ];
    };
    # Owner's Seagate Backup Plus USB HDD, reformatted exFAT 2026-12-14 (low-prio storage).
    "/srv/seagate" = {
      device = "/dev/disk/by-uuid/7F5F-F690";
      fsType = "exfat";
      noCheck = true; # no automatic fsck repair on the owner's data
      options = [
        "uid=1000"
        "gid=100"
        "fmask=0133"
        "dmask=0022"
        "nofail"
        # No x-systemd.automount: the disk is mounted directly, so the automount unit failed
        # on every switch ("already a mount point").
        "x-systemd.device-timeout=10s"
      ];
    };
  };

  swapDevices = []; # zram configured in server.nix

  nixpkgs.hostPlatform = "x86_64-linux";
}
