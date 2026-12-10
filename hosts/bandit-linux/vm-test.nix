# Test-only disk image of Bandit Linux (flake output bandit-linux-vmtest): the same
# labels as the real SSD layout (ESP BANDIT-ESP, LUKS2 on GPT name BANDIT-ROOT, btrfs
# subvolumes), built by disko into a qcow2 with the bootloader installed.
# Test passphrase and password live only here; the real host has neither.
# The raw image can be flashed to a spare USB stick for an early hardware test; change
# the LUKS passphrase and the password first (docs/bandit-linux-hardware-test.md).
{
  inputs,
  pkgs,
  ...
}: {
  imports = [inputs.disko.nixosModules.disko];

  users.users.vino.initialPassword = "test";
  # Serial console for the scripted test (LUKS prompt and a login on ttyS0).
  boot.kernelParams = ["console=tty0" "console=ttyS0,115200"];

  disko = {
    # The host's own fileSystems/luks (by label) stay in charge; disko only builds the image.
    enableConfig = false;
    imageBuilder.imageFormat = "qcow2";
    memSize = 4096;
    devices.disk.ssd = {
      type = "disk";
      device = "/dev/vda";
      imageSize = "48G";
      content = {
        type = "gpt";
        partitions = {
          esp = {
            label = "BANDIT-ESP";
            size = "1G";
            type = "EF00";
            content = {
              type = "filesystem";
              format = "vfat";
              extraArgs = ["-n" "BANDIT-ESP"];
              mountpoint = "/boot";
              mountOptions = ["fmask=0077" "dmask=0077"];
            };
          };
          root = {
            label = "BANDIT-ROOT";
            size = "100%";
            content = {
              type = "luks";
              name = "bandit";
              passwordFile = toString (pkgs.writeText "test-luks-passphrase" "test");
              settings.allowDiscards = false;
              content = {
                type = "btrfs";
                subvolumes = {
                  "@".mountpoint = "/";
                  "@home".mountpoint = "/home";
                  "@nix".mountpoint = "/nix";
                };
              };
            };
          };
        };
      };
    };
  };
}
