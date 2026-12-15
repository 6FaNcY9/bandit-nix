{
  config,
  lib,
  pkgs,
  inputs,
  ...
}: {
  services = {
    greetd = {
      enable = true;
      useTextGreeter = true;
      settings.default_session.command = "${pkgs.tuigreet}/bin/tuigreet --time --remember --cmd start-hyprland";
    };

    # For mounting/unmounting drives in file managers.
    udisks2.enable = true;
    gvfs.enable = true;

    # Gnome Keyring - needed for nm-applet to prompt for wifi passwords
    gnome.gnome-keyring.enable = true;

    blueman.enable = true;
  };

  # programs.hyprland enables XWayland, registers the session with greetd,
  # and wires xdg.portal (extraPortals + configPackages) automatically.
  programs.hyprland = {
    enable = true;
    xwayland.enable = true;
  };

  security.pam.services.greetd.enableGnomeKeyring = true;
  # hyprlock's own PAM service (finger or password); without it hyprlock falls back to su's.
  security.pam.services.hyprlock = {};

  # Bluetooth
  hardware.bluetooth = {
    enable = true;
    powerOnBoot = false;
  };
  # btmon for the live Bluetooth log (bt-log): the HCI monitor socket needs CAP_NET_RAW. Same
  # group as the dumpcap wrapper (wireshark members can already sniff bluetooth-monitor), less capability.
  security.wrappers.btmon = {
    source = "${config.hardware.bluetooth.package}/bin/btmon";
    owner = "root";
    group = "wireshark";
    permissions = "u+rx,g+x";
    capabilities = "cap_net_raw+ep";
  };

  environment.systemPackages = [
    pkgs.brightnessctl
    # System-wide so polkit finds its action (fingerprint unlock of the
    # browser extension); the app writes its own Firefox native-messaging manifest.
    pkgs.bitwarden-desktop
    inputs.claude-desktop.packages.${pkgs.stdenv.hostPlatform.system}.default
  ];

  # Brave reads the same policy dir Stylix's chromium target feeds
  # (BrowserThemeColor); turn off its crypto/VPN/AI extras there too.
  programs.chromium.extraOpts = {
    BraveRewardsDisabled = true;
    BraveWalletDisabled = true;
    BraveVPNDisabled = true;
    BraveAIChatEnabled = false;
  };

  # Polkit for privilege escalation in GUI apps (e.g. software updater).
  # libvirt on qemu:///system is root-equivalent (a VM can mount the host
  # disk). NixOS's own libvirtd module appends a rule that auto-approves
  # org.libvirt.unix.manage for the libvirtd group; polkit uses the first rule
  # that returns a result, so this one is placed before it (mkBefore) and
  # demands admin authentication through the polkit agent in the Hyprland
  # session instead. ci/local-privilege.nix keeps the order honest.
  security.polkit = {
    enable = true;
    extraConfig = lib.mkBefore ''
      polkit.addRule(function(action, subject) {
        if (action.id == "org.libvirt.unix.manage" &&
            subject.isInGroup("libvirtd")) {
          return polkit.Result.AUTH_ADMIN_KEEP;
        }
      });
    '';
  };
  # Needed for GTK apps
  programs.dconf.enable = true;
  hardware.acpilight.enable = true;

  # XDG portals for sandboxed apps (flatpak, snap, etc.) — programs.hyprland
  # adds xdg-desktop-portal-hyprland on top of this for screen sharing.
  xdg.portal = {
    enable = true;
    extraPortals = [pkgs.xdg-desktop-portal-gtk];
    config.common.default = "gtk";
    config.hyprland.default = ["hyprland" "gtk"];
  };
}
