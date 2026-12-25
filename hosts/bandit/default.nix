{
  lib,
  pkgs,
  repoConfig,
  ...
}: {
  imports = [
    ./hardware.nix
    ./farben.nix
  ];

  networking.hostName = "bandit";
  system.stateVersion = "25.11";

  bandit.bsearch.enable = true;
  bandit.hackBrowser.enable = true;

  # No NOPASSWD sudo rule for nixos-rebuild: it would give any process running
  # as the user passwordless root via `--flake /tmp/x`. Rebuild with `nh`
  # (aliases ns/nt), which asks for the sudo password or fingerprint.

  # Gruvbox light variant — pick "light" from the GRUB menu, or switch live:
  # sudo /run/current-system/specialisation/light/bin/switch-to-configuration switch
  # mkForce: stylix options are plain-priority in nixos/theme.nix, so the
  # specialisation must win the definition conflict explicitly.
  specialisation.light.configuration = {
    stylix.base16Scheme = lib.mkForce ../../themes/gruvbox-light.yaml;
    stylix.polarity = lib.mkForce "light";
  };

  # Grey Console, the laptop look until 2026-12-03, and Signature Dark, the
  # look until 2026-12-10 (Gruvbox is the default now, modules/desktop/theme.nix).
  # Pick "grey-console" or "signature" in GRUB, or switch live:
  # sudo /run/current-system/specialisation/signature/bin/switch-to-configuration switch
  # Back to Gruvbox: boot the default GRUB entry, or
  # sudo /nix/var/nix/profiles/system/bin/switch-to-configuration switch
  specialisation.grey-console.configuration = {
    stylix.base16Scheme = lib.mkForce ../../themes/material-sand-dark.yaml;
  };
  specialisation.signature.configuration = {
    stylix.base16Scheme = lib.mkForce ../../themes/signature-dark.yaml;
  };

  # ── Bootloader (GRUB + EFI) ───────────────────────────────────────────────
  boot.loader = {
    grub = {
      enable = true;
      device = "nodev";
      efiSupport = true;
      useOSProber = false;
      configurationLimit = 10;
      # Stylix also sets splashImage — mkForce prevents conflict.
      # Disabled to avoid pulling nixos-icons (~500MB) in CI builds.
      splashImage = lib.mkForce null;
    };
    efi.canTouchEfiVariables = true;
  };

  # Framework 13 AMD 7040: s2idle is the only working suspend mode.
  boot.kernelParams = ["mem_sleep_default=s2idle"];

  # Framework 13 AMD hardware support.
  services = {
    fprintd.enable = true;
    # upower provides battery status used by status bars and desktop apps.
    upower.enable = true;
    # Laptop tailnet access: reach bandit-lab (100.125.161.81) from any
    # network without the Cloudflare Access browser flow. The lab enables its
    # own tailscaled in hosts/bandit-lab/services/webhost/default.nix.
    tailscale.enable = true;
    # iOS device pairing over USB (SideStore/iloader sideloading).
    usbmuxd.enable = true;
    # Per-interface traffic for the Grafana "Netzwerk" dashboard; the lab
    # scrapes it over the tailnet (prometheus job "laptop"). Bound to the
    # tailnet address and opened on tailscale0 only, never on the LAN or WAN.
    prometheus.exporters.node = {
      enable = true;
      listenAddress = repoConfig.lab.workstationTailscaleIp;
      port = 9100;
      enabledCollectors = ["netdev"];
    };
    # Tap AltGr for space, hold it (>200ms, not mid-typing) to keep AltGr
    # symbols (@ { } [ ] \ |) on the Austrian layout. Built-in keyboard only
    # (0001:0001, AT Translated Set 2); its own space key works again.
    keyd = {
      enable = true;
      keyboards.internal = {
        ids = ["0001:0001"];
        settings.main = {
          rightalt = "overloadi(space, overloadt2(altgr, space, 200), 150)";
        };
      };
    };
  };

  # Finger stays for sudo and hyprlock but not the login screen (greetd uses the
  # login stack): a finger login gives gkr-pam no password, so the login keyring stays locked.
  security.pam.services.login.fprintAuth = false;

  # Random MAC per network, stable per SSID: defeats cross-network
  # tracking without breaking captive portals or per-network DHCP leases.
  networking.networkmanager.wifi.macAddress = "stable";
  # The node exporter is reachable from the tailnet only (lab scrape).
  networking.firewall.interfaces.tailscale0.allowedTCPPorts = [9100];
  # node-exporter binds the tailnet IP; wait for tailscale and retry so a boot
  # where the address appears late does not leave the exporter dead.
  systemd.services.prometheus-node-exporter = {
    after = ["tailscaled.service"];
    wants = ["tailscaled.service"];
    serviceConfig = {
      Restart = "on-failure";
      RestartSec = 5;
    };
  };
  # AMD CPU microcode updates — applied at boot for security and stability.
  # Redistributable firmware blobs for WiFi (ath11k) and Bluetooth.
  hardware = {
    cpu.amd.updateMicrocode = true;
    enableRedistributableFirmware = true;
  };
  # DigiSpark (ATtiny85) micronucleus bootloader: the logged-in user may flash it.
  # NetHunter phone in HID mode (clones Logitech Wave 046d:c317): let the logged-in
  # user grab its input nodes, so QEMU can forward the phone's keystrokes into the
  # pentest VM (input-linux grab) instead of them leaking to the host.
  services.udev.extraRules = ''
    SUBSYSTEM=="usb", ATTR{idVendor}=="16d0", ATTR{idProduct}=="0753", TAG+="uaccess"
    SUBSYSTEM=="input", ATTRS{idVendor}=="046d", ATTRS{idProduct}=="c317", TAG+="uaccess"
  '';
  # headsetcontrol's 70-headsets.rules: uaccess must run before 73-seat-late, extraRules lands in 99
  services.udev.packages = [pkgs.headsetcontrol];

  # ── Programs ───────────────────────────────────────────────
  programs = {
    nix-ld.enable = true;
  };
}
