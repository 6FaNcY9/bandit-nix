{
  config,
  pkgs,
  ...
}: let
  # Live Bluetooth log; btmon runs through the cap_net_raw wrapper (modules/desktop/desktop.nix).
  btLog = pkgs.writeShellApplication {
    name = "bt-log";
    runtimeInputs = [pkgs.gawk]; # journalctl: the system one on PATH
    text = "BTMON=/run/wrappers/bin/btmon\n" + builtins.readFile ../../../tools/bt-log.sh;
  };

  # bt-menu (pkgs/sysmenu) with the repo palette; its raw view and event timeline read bt-log.
  c = config.look.text;
  s = config.lib.stylix.colors.withHashtag;
  btMenu = pkgs.writeShellApplication {
    name = "bt-menu";
    text = ''
      export BT_LOG=${btLog}/bin/bt-log
      export BT_MENU_COLORS='bg=${s.base00},panel=${s.base01},border=${s.base02},text=${s.base05},dim=${c.base04},ok=${c.base0B},warn=${c.base0A},err=${c.base08},focus=${config.look.focus}'
      exec ${pkgs.callPackage ../../../pkgs/sysmenu {}}/bin/bt-menu "$@"
    '';
  };

  # Waybar click target: focus the open window instead of starting a second one.
  btSicht = pkgs.writeShellApplication {
    name = "bt-sicht";
    runtimeInputs = [pkgs.jq pkgs.kitty pkgs.util-linux];
    text = ''
      addr=$( (hyprctl clients -j 2>/dev/null || echo '[]') | jq -r 'first(.[] | select(.class == "bt-menu") | .address) // empty')
      if [ -n "$addr" ]; then
        hyprctl dispatch "hl.dsp.focus({ window = \"address:$addr\" })" >/dev/null
      else
        setsid -f kitty --class bt-menu --title Bluetooth ${btMenu}/bin/bt-menu >/dev/null 2>&1
      fi
    '';
  };
in {
  home.packages = [btLog btMenu btSicht];
  programs.waybar.settings.bottomBar.bluetooth = {
    on-click = "${btSicht}/bin/bt-sicht";
    on-click-right = "${pkgs.blueman}/bin/blueman-manager"; # fallback GUI
  };
}
