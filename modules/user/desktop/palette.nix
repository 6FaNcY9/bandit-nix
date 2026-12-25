{
  config,
  pkgs,
  ...
}: let
  # Accents here are text: the look's readable siblings (look.nix).
  colors = config.look.text;

  # Super+Space command palette. Its menus (lage, waybar-target, keybinds-menu, net-menu,
  # powermenu, hypr-cockpit, hypr-screenshot, liefern) are reached through ~/.local/bin and hyprctl
  # through the system PATH (Hyprland comes from the system module), not runtimeInputs.
  palette = pkgs.writeShellApplication {
    name = "palette";
    runtimeInputs = [config.programs.rofi.package pkgs.jq pkgs.coreutils pkgs.gnused pkgs.gnugrep pkgs.mako config.desktop.ruhe pkgs.kitty pkgs.cliphist pkgs.wl-clipboard pkgs.libnotify pkgs.xdg-utils];
    text = "MELDUNGEN=${config.desktop.meldungen} PAL_DIM='${colors.base03}' PAL_WARN='${colors.base0A}'\n" + builtins.readFile ../../../tools/palette.sh;
  };
in {
  home.file.".local/bin/palette".source = "${palette}/bin/palette";
}
