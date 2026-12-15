{
  config,
  pkgs,
  ...
}: let
  # wiremix theme from the repo palette (same roles as bt-menu in bluetooth.nix).
  c = config.look.text;
  focus = {fg = config.look.focus;};
  dim = {fg = c.base04;};
  wiremixConfig = (pkgs.formats.toml {}).generate "wiremix.toml" {
    theme = "bandit";
    themes.bandit = {
      selector = focus;
      tab_selected = focus // {add_modifier = "BOLD";};
      tab_marker = focus;
      default_device = focus;
      default_stream = focus;
      list_more = dim;
      volume_empty = dim;
      volume_filled = focus;
      meter_inactive = dim;
      meter_active = {fg = c.base0B;};
      meter_overload = {fg = c.base08;};
      meter_center_inactive = dim;
      meter_center_active = {fg = c.base0B;};
      dropdown_selected = focus // {add_modifier = "REVERSED";};
      dropdown_more = dim;
      help_more = dim;
    };
  };

  # Waybar click target: focus the open window instead of starting a second one.
  audioMenu = pkgs.writeShellApplication {
    name = "audio-menu";
    runtimeInputs = [pkgs.jq pkgs.kitty pkgs.util-linux];
    text = ''
      addr=$( (hyprctl clients -j 2>/dev/null || echo '[]') | jq -r 'first(.[] | select(.class == "audio-menu") | .address) // empty')
      if [ -n "$addr" ]; then
        hyprctl dispatch "hl.dsp.focus({ window = \"address:$addr\" })" >/dev/null
      else
        setsid -f kitty --class audio-menu --title Ton ${pkgs.wiremix}/bin/wiremix -c ${wiremixConfig} >/dev/null 2>&1
      fi
    '';
  };
in {
  home.packages = [audioMenu];
  programs.waybar.settings.bottomBar.pulseaudio = {
    on-click = "${audioMenu}/bin/audio-menu";
    on-click-middle = "${pkgs.pulseaudio}/bin/pactl set-sink-mute @DEFAULT_SINK@ toggle";
    on-click-right = "${pkgs.pavucontrol}/bin/pavucontrol"; # fallback GUI
  };
}
