{
  config,
  pkgs,
  lib,
  ...
}: let
  lua = lib.generators.mkLuaInline;
  rgb = color: "rgb(${lib.removePrefix "#" color})";
  windowRule = spec: {_args = [spec];};

  startupCommands = [
    # Attach the PAM-unlocked keyring to the session bus before any app asks for
    # secrets; otherwise D-Bus spawns a fresh, locked daemon that prompts.
    "${pkgs.gnome-keyring}/bin/gnome-keyring-daemon --start --components=secrets"
    "${pkgs.networkmanagerapplet}/bin/nm-applet"
    "${pkgs.polkit_gnome}/libexec/polkit-gnome-authentication-agent-1"
    "${pkgs.blueman}/bin/blueman-applet"
    "${pkgs.wl-clipboard}/bin/wl-paste --type text --watch ${pkgs.cliphist}/bin/cliphist store"
    "${pkgs.wl-clipboard}/bin/wl-paste --type image --watch ${pkgs.cliphist}/bin/cliphist store"
  ];
  startupHandler = lib.concatMapStringsSep "\n" (command: "  hl.exec_cmd(${builtins.toJSON command})") startupCommands;

  windowRules = map windowRule [
    {
      # Ignore client requests to start maximized. kitty asks for it, which put
      # every new terminal into the maximized state (full work area, bar still
      # visible) until toggled twice with Mod+F. Same rule as Hyprland's own
      # default configuration.
      name = "ignore-client-maximize";
      match.class = ".*";
      suppress_event = "maximize";
    }
    {
      name = "pavucontrol";
      match.class = "^(pavucontrol|org.pulseaudio.pavucontrol)$";
      float = true;
      size = "900 600";
      center = true;
    }
    {
      # Bluetooth TUI opened from the Waybar Bluetooth module.
      name = "bluetui";
      match.class = "^(bluetui)$";
      float = true;
      size = "1100 700";
      center = true;
    }
    {
      name = "blueman-manager";
      match.class = "^(blueman-manager)$";
      float = true;
      size = "720 520";
      center = true;
    }
    {
      name = "picture-in-picture";
      match.title = "^(Picture-in-Picture)$";
      float = true;
      pin = true;
    }
    {
      # satty (hypr-screenshot's editor) floats so it never joins a tab group.
      # max_size: a tall selection would put its bottom toolbar under the Waybar.
      name = "satty";
      match.class = "^(com\\.gabm\\.satty)$";
      float = true;
      max_size = "monitor_w*0.9 monitor_h*0.85";
      center = true;
    }
    {
      name = "hyprland-shortcuts";
      match.title = "^(Hyprland Shortcuts)$";
      float = true;
      size = "800 560";
      center = true;
    }
    {
      # Cockpit log pane (hypr-cockpit): auto_group must not turn it into a tab,
      # and it must not take focus from the work window.
      name = "cockpit-log";
      match.class = "^cockpit-log$";
      group = "deny";
      tile = true;
      no_initial_focus = true;
    }
    # Fixed workspaces; the waybar workspace labels in ../waybar.nix follow this layout.
    {
      name = "web";
      match.class = "^(firefox|brave-browser)$";
      workspace = "2";
    }
    {
      name = "docs";
      match.class = "^(org.kde.okular|obsidian|libreoffice.*|soffice.*)$";
      workspace = "3";
    }
    {
      # The main window tiles by default; only its title starts with the version.
      name = "prism";
      match.class = "^(org.prismlauncher.PrismLauncher)$";
      workspace = "4";
    }
    {
      # Mod downloads, instance settings, console and crash log float.
      name = "prism-dialogs";
      match.class = "^(org.prismlauncher.PrismLauncher)$";
      match.title = "negative:^Prism Launcher [0-9].*$";
      float = true;
      center = true;
    }
    {
      # hypridle locks after 600 s; AFK in game must not lock the session.
      name = "minecraft";
      match.class = "^(com.mojang.minecraft.*|Minecraft.*)$";
      workspace = "4";
      fullscreen = true;
      idle_inhibit = "focus";
    }
    {
      # Started in the background; must not steal focus.
      name = "comms";
      match.class = "^(thunderbird|vesktop)$";
      workspace = "6 silent";
    }
    {
      name = "files";
      match.class = "^(pcmanfm)$";
      workspace = "7";
    }
    {
      name = "media";
      match.class = "^(mpv|qemu)$"; # qemu: ~/win-vm/run-vm.sh (-display gtk)
      workspace = "8";
    }
    {
      name = "scrcpy";
      match.class = "^(.scrcpy-wrapped|scrcpy)$";
      workspace = "9";
      float = true;
      center = true;
    }
    {
      name = "bitwarden";
      match.class = "^(Bitwarden|bitwarden)$";
      float = true;
      size = "1000 700";
      center = true;
    }
    # hyprbars effects (registered by the plugin, settings.nix loads it).
    {
      name = "title-focus";
      match.focus = true;
      "hyprbars:title_color" = rgb config.look.focusText;
    }
    {
      # Tab groups already have the groupbar as their title line.
      name = "title-group";
      match.group = true;
      "hyprbars:no_bar" = true;
    }
  ];
in {
  wayland.windowManager.hyprland.settings = {
    on = {
      _args = [
        "hyprland.start"
        (lua ''
          function()
          ${startupHandler}
          end
        '')
      ];
    };

    window_rule = windowRules;
  };
}
